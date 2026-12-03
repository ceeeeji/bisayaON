from PIL import Image, ImageEnhance, ImageFilter, ImageOps


def preprocess_image(image: Image.Image) -> Image.Image:
    """
    Preprocess an image before OCR using the same pipeline
    used during bisayaON OCR testing.
    """

    # Convert to grayscale
    processed = image.convert("L")

    # Automatically improve contrast
    processed = ImageOps.autocontrast(processed)

    # Increase image size for smaller text
    processed = processed.resize(
        (processed.width * 2, processed.height * 2),
        Image.Resampling.LANCZOS,
    )

    # Mild contrast enhancement
    processed = ImageEnhance.Contrast(processed).enhance(1.4)

    # Sharpen text slightly
    processed = processed.filter(ImageFilter.SHARPEN)

    return processed