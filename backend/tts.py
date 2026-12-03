from io import BytesIO
from threading import Lock

import numpy as np
import torch
from fastapi import APIRouter, Depends, HTTPException, Response, status
from pydantic import BaseModel, Field, field_validator
from scipy.io.wavfile import write
from transformers import AutoTokenizer, VitsModel

from models import User
from security import get_current_user


router = APIRouter(
    prefix="/api/tts",
    tags=["text-to-speech"],
)


MODEL_NAME = "facebook/mms-tts-ceb"

_tokenizer = None
_model = None

_model_load_lock = Lock()
_inference_lock = Lock()


class TTSRequest(BaseModel):
    text: str = Field(
        min_length=1,
        max_length=2000,
    )

    @field_validator("text")
    @classmethod
    def validate_text(cls, value: str) -> str:
        value = value.strip()

        if not value:
            raise ValueError(
                "Text must not be empty."
            )

        return value


def _load_tts_model():
    global _tokenizer
    global _model

    if _tokenizer is not None and _model is not None:
        return _tokenizer, _model

    with _model_load_lock:
        if _tokenizer is None:
            _tokenizer = AutoTokenizer.from_pretrained(
                MODEL_NAME
            )

        if _model is None:
            _model = VitsModel.from_pretrained(
                MODEL_NAME
            )

            _model.eval()

    return _tokenizer, _model


@router.post(
    "",
    response_class=Response,
    responses={
        200: {
            "content": {
                "audio/wav": {}
            },
            "description": "Generated Cebuano WAV audio.",
        }
    },
)
def generate_speech(
    data: TTSRequest,
    _current_user: User = Depends(get_current_user),
) -> Response:
    try:
        tokenizer, model = _load_tts_model()

    except Exception as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=(
                "The text-to-speech model could not be loaded."
            ),
        ) from exc

    try:
        inputs = tokenizer(
            data.text,
            return_tensors="pt",
        )

        with _inference_lock:
            with torch.no_grad():
                waveform = model(
                    **inputs
                ).waveform

        audio = (
            waveform
            .squeeze()
            .cpu()
            .numpy()
        )

        peak = float(
            np.max(
                np.abs(audio)
            )
        )

        if peak > 0:
            audio = audio / peak

        pcm_audio = (
            np.clip(
                audio,
                -1.0,
                1.0,
            )
            * 32767
        ).astype(np.int16)

        wav_buffer = BytesIO()

        write(
            wav_buffer,
            rate=model.config.sampling_rate,
            data=pcm_audio,
        )

        audio_bytes = wav_buffer.getvalue()

    except Exception as exc:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=(
                "Speech generation failed."
            ),
        ) from exc

    return Response(
        content=audio_bytes,
        media_type="audio/wav",
        headers={
            "Content-Disposition": (
                'inline; filename="bisayaon_tts.wav"'
            ),
            "Cache-Control": "no-store",
        },
    )