from pathlib import Path
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException, status
from fastapi.responses import JSONResponse
from google import genai
from google.genai import errors, types
from pydantic import (
    BaseModel,
    Field,
    SecretStr,
    field_validator,
    model_validator,
)
from pydantic_settings import BaseSettings, SettingsConfigDict

from models import User, DocumentRecord, TranslationRecord
from database import get_db
from sqlalchemy import select
from sqlalchemy.orm import Session
from fastapi import Query
from datetime import datetime
from pydantic import ConfigDict
from security import get_current_user
from translation_guard import UNTRANSLATABLE_MARKER, obviously_unreadable, model_could_not_translate


class TranslationSettings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=Path(__file__).resolve().parent / ".env",
        env_file_encoding="utf-8",
        extra="ignore",
        hide_input_in_errors=True,
    )

    GEMINI_API_KEY: SecretStr
    GEMINI_MODEL: str


settings = TranslationSettings()

client = genai.Client(
    api_key=settings.GEMINI_API_KEY.get_secret_value()
)


router = APIRouter(
    prefix="/api/translations",
    tags=["translations"],
)


LanguageCode = Literal["en", "ceb"]


LANGUAGE_NAMES = {
    "en": "English",
    "ceb": "Cebuano/Bisaya",
}


class TranslationRequest(BaseModel):
    text: str = Field(
        min_length=1,
        max_length=20_000,
    )

    source_language: LanguageCode
    target_language: LanguageCode
    save_history: bool = False
    document_id: int | None = Field(default=None, ge=1, le=2147483647)

    @field_validator("text")
    @classmethod
    def validate_text(cls, value: str) -> str:
        value = value.strip()

        if not value:
            raise ValueError(
                "Text must not be empty."
            )

        return value

    @model_validator(mode="after")
    def validate_languages(self):
        if self.source_language == self.target_language:
            raise ValueError(
                "Source and target languages must be different."
            )

        return self


class TranslationResponse(BaseModel):
    source_language: LanguageCode
    target_language: LanguageCode
    original_text: str
    translated_text: str


def _build_translation_instruction(
    source_language: LanguageCode,
    target_language: LanguageCode,
) -> str:
    source_name = LANGUAGE_NAMES[source_language]
    target_name = LANGUAGE_NAMES[target_language]

    return f"""
You are the translation engine for bisayaON.

Translate from {source_name} to {target_name}.

Your goal is to produce a natural, fluent translation that preserves
the meaning, tone, and intent of the source text.

GENERAL RULES:

1. Translate meaning and intent, not individual words literally.

2. Produce natural sentences that a native speaker of the target
   language would reasonably use.

3. Preserve the tone of the source:
   - casual text should remain casual
   - formal text should remain formal
   - warnings and signage should remain concise and direct
   - polite instructions should remain polite

4. Preserve names, numbers, dates, measurements, punctuation,
   and line breaks whenever reasonable.

5. Do not add information that does not exist in the source.

6. Do not explain the translation.

7. Do not include labels such as "Translation:".

8. Return only the translated text.

READABILITY RULE:

First decide whether the source contains any reasonably interpretable
meaning. Accept short signs, names, acronyms, numbers alongside words,
informal Cebuano, and imperfect OCR whenever a plausible meaning exists.
Do not reject a phrase merely because it is unusual or misspelled.
Only if the source is entirely unintelligible, return exactly
{UNTRANSLATABLE_MARKER} and nothing else. Never invent a translation for
random letters or meaningless character sequences.

CEBUANO / BISAYA RULES:

9. Use natural contemporary Cebuano commonly understood in the
   Philippines.

10. Avoid unnecessarily mixing Tagalog into Cebuano.

11. For public signs, notices, or instructions addressed to a general
    audience, prefer natural public-address wording such as "inyong"
    rather than singular wording such as "imong" when appropriate.

12. Cebuano conversational particles such as:
    "oi", "ba", "bitaw", "lagi", "ra", "gyud", and "jud"
    should be interpreted according to their meaning and tone.
    Do not force a literal English equivalent when doing so sounds
    unnatural.

13. Understand common Cebuano contractions, informal spelling,
    conversational wording, and minor spelling mistakes when the
    intended meaning is reasonably clear.

14. If a source phrase is grammatically informal, translate its
    intended meaning naturally instead of copying its grammar.

EXAMPLES OF THE DESIRED STYLE:

Cebuano:
"Lisod kaayo ang kahimtang karon, oi."
Natural English:
"The situation is really difficult right now."

Cebuano:
"Palihug hugasi ang inyong mga kamot."
Natural English:
"Please wash your hands."

English:
"Please wash your hands before entering."
Natural Cebuano:
"Palihug hugasi ang inyong mga kamot sa dili pa mosulod."

These examples demonstrate translation style only.
Do not copy them unless they match the user's text.
""".strip()


@router.post(
    "",
    response_model=TranslationResponse,
    responses={422: {"description": "No readable text to translate or invalid request"}},
)
def translate_text(
    data: TranslationRequest,
    _current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> TranslationResponse | JSONResponse:
    if data.document_id is not None:
        if not data.save_history:
            raise HTTPException(400, "A source document can only be linked to a saved translation.")
        if db.scalar(select(DocumentRecord.id).where(DocumentRecord.id == data.document_id, DocumentRecord.owner_user_id == _current_user.id)) is None:
            raise HTTPException(404, "Source document not found.")
    if obviously_unreadable(data.text):
        return _untranslatable_response()
    source_name = LANGUAGE_NAMES[
        data.source_language
    ]

    target_name = LANGUAGE_NAMES[
        data.target_language
    ]

    system_instruction = _build_translation_instruction(
        data.source_language,
        data.target_language,
    )

    prompt = (
        f"Translate the following text from {source_name} "
        f"to {target_name}.\n\n"
        f"<source_text>\n{data.text}\n</source_text>"
    )

    try:
        response = client.models.generate_content(
            model=settings.GEMINI_MODEL,
            contents=prompt,
            config=types.GenerateContentConfig(
                system_instruction=system_instruction,
                temperature=0.0,
            ),
        )

    except errors.APIError as exc:
        if exc.code == 429:
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail=(
                    "The translation service is temporarily busy. "
                    "Please try again shortly."
                ),
            ) from exc

        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=(
                "The translation service could not complete "
                "the request."
            ),
        ) from exc

    translated_text = (
        response.text.strip()
        if response.text
        else ""
    )

    if model_could_not_translate(translated_text):
        return _untranslatable_response()

    if not translated_text:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=(
                "The translation service returned "
                "an empty response."
            ),
        )

    if data.save_history:
        # Recheck and lock the optional source after the external API call.
        if data.document_id is not None and db.scalar(select(DocumentRecord.id).where(DocumentRecord.id == data.document_id, DocumentRecord.owner_user_id == _current_user.id).with_for_update()) is None:
            raise HTTPException(404, "Source document not found.")
        db.add(TranslationRecord(user_id=_current_user.id, document_id=data.document_id,
            original_text=data.text, translated_text=translated_text,
            source_language=data.source_language, target_language=data.target_language))
        db.commit()
    return TranslationResponse(
        source_language=data.source_language,
        target_language=data.target_language,
        original_text=data.text,
        translated_text=translated_text,
    )


def _untranslatable_response() -> JSONResponse:
    return JSONResponse(
        status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
        content={
            "error_code": "untranslatable_text",
            "detail": "No readable words to translate. Check the text and try again.",
        },
    )

class SavedTranslation(TranslationResponse):
    model_config = ConfigDict(from_attributes=True)
    id: int
    document_id: int | None
    created_at: datetime


@router.get("/history", response_model=list[SavedTranslation])
def translation_history(user: User = Depends(get_current_user), db: Session = Depends(get_db),
                        offset: int = Query(0, ge=0), limit: int = Query(25, ge=1, le=100)):
    return db.scalars(select(TranslationRecord).where(TranslationRecord.user_id == user.id)
                      .order_by(TranslationRecord.created_at.desc(), TranslationRecord.id.desc()).offset(offset).limit(limit)).all()


@router.delete("/history/{translation_id}", status_code=204)
def delete_translation(translation_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    record = db.scalar(select(TranslationRecord).where(TranslationRecord.id == translation_id, TranslationRecord.user_id == user.id))
    if record is None:
        raise HTTPException(404, "Translation not found.")
    db.delete(record)
    db.commit()
