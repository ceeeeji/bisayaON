"""Cebuano speech synthesis; retains the existing authenticated WAV API."""
import base64
import logging
import time
import wave
from io import BytesIO
from pathlib import Path
from threading import Lock
from typing import Literal

import httpx
from fastapi import APIRouter, Depends, HTTPException, Response, status
from pydantic import BaseModel, Field, SecretStr, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

from models import User
from security import get_current_user

logger = logging.getLogger("uvicorn.error")
router = APIRouter(prefix="/api/tts", tags=["text-to-speech"])


class TTSSettings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=Path(__file__).resolve().parent / ".env",
        env_file_encoding="utf-8",
        extra="ignore",
        hide_input_in_errors=True,
    )

    TTS_PROVIDER: Literal["mms", "gemini", "hybrid"] = "mms"
    GEMINI_API_KEY: SecretStr | None = None
    GEMINI_TTS_MODEL: str = "gemini-3.8-flash-tts"
    GEMINI_TTS_VOICE: str = "Ludo"
    GEMINI_TTS_COOLDOWN_SECONDS: int = Field(default=300, ge=60, le=86400)


settings = TTSSettings()
MODEL_NAME = "facebook/mms-tts-ceb"
SPEECH_STYLE = (
    "Natural Filipino Cebuano with a Mindanao Bisaya accent. "
    "Clear pronunciation, moderate speaking pace, and natural intonation."
)
_tokenizer = None
_model = None
_model_load_lock = Lock()
_inference_lock = Lock()
_gemini_lock = Lock()
_gemini_unavailable_until = 0.0


class TTSRequest(BaseModel):
    text: str = Field(min_length=1, max_length=2000)

    @field_validator("text")
    @classmethod
    def validate_text(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Text must not be empty.")
        return value


class GeminiUnavailable(Exception):
    """Temporary service failure eligible for local fallback."""

    def __init__(self, code: int):
        self.code = code
        super().__init__(f"Gemini unavailable ({code})")


def _validate_wav(audio_bytes: bytes) -> bytes:
    if audio_bytes[:4] != b"RIFF" or audio_bytes[8:12] != b"WAVE":
        raise ValueError("Invalid WAV header.")
    with wave.open(BytesIO(audio_bytes), "rb") as wav:
        frames = wav.getnframes()
        if frames <= 0 or wav.getframerate() <= 0:
            raise ValueError("Empty WAV audio.")
        # Check that the declared PCM frames actually exist.
        expected = frames * wav.getnchannels() * wav.getsampwidth()
        if expected != len(wav.readframes(frames)):
            raise ValueError("Incomplete WAV audio.")
    return audio_bytes


def _load_tts_model():
    global _tokenizer, _model
    # Import lazily: Gemini-only requests do not load the local model.
    from transformers import AutoTokenizer, VitsModel

    with _model_load_lock:
        if _tokenizer is None:
            _tokenizer = AutoTokenizer.from_pretrained(MODEL_NAME)
        if _model is None:
            model = VitsModel.from_pretrained(MODEL_NAME)
            model.eval()
            _model = model
        return _tokenizer, _model


def _generate_mms(text: str) -> bytes:
    import numpy as np
    import torch
    from scipy.io.wavfile import write

    tokenizer, model = _load_tts_model()
    inputs = tokenizer(text, return_tensors="pt")
    with _inference_lock, torch.no_grad():
        waveform = model(**inputs).waveform
    audio = waveform.squeeze().cpu().numpy()
    peak = float(np.max(np.abs(audio)))
    if peak > 0:
        audio = audio / peak
    pcm = (np.clip(audio, -1.0, 1.0) * 32767).astype(np.int16)
    buffer = BytesIO()
    write(buffer, rate=model.config.sampling_rate, data=pcm)
    return _validate_wav(buffer.getvalue())


def _generate_gemini(text: str) -> bytes:
    global _gemini_unavailable_until
    from google import genai
    from google.genai import errors

    if settings.GEMINI_API_KEY is None or not settings.GEMINI_API_KEY.get_secret_value().strip():
        raise HTTPException(status_code=503, detail="Gemini TTS is not configured.")

    # Only one Gemini request in flight per backend process. Other hybrid
    # requests can use MMS instead of waiting or consuming more quota.
    if not _gemini_lock.acquire(blocking=False):
        raise GeminiUnavailable(429)
    try:
        if time.monotonic() < _gemini_unavailable_until:
            raise GeminiUnavailable(429)
        try:
            with genai.Client(
                api_key=settings.GEMINI_API_KEY.get_secret_value(),
                http_options={
                    "api_version": "v1beta",
                    "timeout": 90000,
                    "retry_options": {"attempts": 1},
                },
            ) as client:
                interaction = client.interactions.create(
                    model=settings.GEMINI_TTS_MODEL,
                    input=[{
                        "type": "user_input",
                        "content": [{
                            "type": "text",
                            "text": text,
                            "annotations": [{
                                "type": "speech_metadata",
                                "style": SPEECH_STYLE,
                            }],
                        }],
                    }],
                    response_format={"type": "audio", "mime_type": "audio/wav"},
                    generation_config={"speech_config": [{"voice": settings.GEMINI_TTS_VOICE}]},
                    store=False,
                )
        except errors.APIError as exc:
            code = getattr(exc, "code", None)
            if code == 429:
                _gemini_unavailable_until = time.monotonic() + settings.GEMINI_TTS_COOLDOWN_SECONDS
                logger.warning("Gemini TTS rate limited; cooldown=%ss", settings.GEMINI_TTS_COOLDOWN_SECONDS)
                raise GeminiUnavailable(429) from None
            if code in (408, 500, 502, 503, 504):
                _gemini_unavailable_until = time.monotonic() + 60
                raise GeminiUnavailable(code) from None
            # Do not silently bypass request/content errors or hide bad configuration.
            logger.warning("Gemini TTS rejected request; status=%s", code)
            raise HTTPException(status_code=502, detail="Gemini TTS could not complete the request.") from None
        except (httpx.TransportError, TimeoutError, ConnectionError):
            _gemini_unavailable_until = time.monotonic() + 60
            raise GeminiUnavailable(503) from None

        usage = getattr(interaction, "usage", None)
        if usage is not None:
            logger.info(
                "Gemini TTS tokens: input=%s output=%s total=%s",
                getattr(usage, "total_input_tokens", None),
                getattr(usage, "total_output_tokens", None),
                getattr(usage, "total_tokens", None),
            )
        output = getattr(interaction, "output_audio", None)
        if output is None or not output.data:
            raise HTTPException(status_code=502, detail="Gemini TTS returned no audio.")
        try:
            return _validate_wav(base64.b64decode(output.data, validate=True))
        except (ValueError, EOFError, wave.Error):
            raise HTTPException(status_code=502, detail="Gemini TTS returned invalid audio.") from None
    finally:
        _gemini_lock.release()


@router.post(
    "",
    response_class=Response,
    responses={200: {"content": {"audio/wav": {}}, "description": "Generated Cebuano WAV audio."}},
)
def generate_speech(
    data: TTSRequest,
    _current_user: User = Depends(get_current_user),
) -> Response:
    started = time.perf_counter()
    provider = settings.TTS_PROVIDER
    actual_provider = "mms"
    if provider in ("gemini", "hybrid"):
        try:
            audio_bytes = _generate_gemini(data.text)
            actual_provider = "gemini"
        except GeminiUnavailable as exc:
            if provider == "gemini":
                if exc.code == 429:
                    raise HTTPException(status_code=429, detail="Gemini TTS is temporarily rate limited. Please try again later.") from None
                raise HTTPException(status_code=503, detail="Gemini TTS is temporarily unavailable.") from None
            logger.info("Gemini TTS unavailable (%s); using local MMS", exc.code)
        except HTTPException:
            raise
        except Exception as exc:
            logger.error("Gemini TTS unexpected error: %s", type(exc).__name__)
            raise HTTPException(status_code=502, detail="Gemini TTS could not complete the request.") from None

    if actual_provider == "mms":
        try:
            audio_bytes = _generate_mms(data.text)
        except Exception as exc:
            logger.error("MMS TTS failed: %s", type(exc).__name__)
            raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="Local speech generation failed.") from None

    logger.info("TTS provider=%s duration=%.2fs", actual_provider, time.perf_counter() - started)
    return Response(
        content=audio_bytes,
        media_type="audio/wav",
        headers={
            "Content-Disposition": 'inline; filename="bisayaon_tts.wav"',
            "Cache-Control": "no-store",
            "X-TTS-Provider": actual_provider,
        },
    )
