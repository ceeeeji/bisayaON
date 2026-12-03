"""Conservative checks around translation input and model output.

The model, not a local dictionary, decides whether unusual text has meaning.
Names, abbreviations, signs, and imperfect OCR must remain eligible.
"""

UNTRANSLATABLE_MARKER = "__BISAYAON_UNTRANSLATABLE_TEXT__"


def obviously_unreadable(text: str) -> bool:
    """Reject only input with no words or a long run of one repeated letter."""
    letters = [character.casefold() for character in text if character.isalpha()]
    if not letters:
        return True
    return len(letters) >= 6 and len(set(letters)) == 1


def model_could_not_translate(output: str) -> bool:
    return output.strip() == UNTRANSLATABLE_MARKER
