from __future__ import annotations

from typing import Optional, Tuple

import cv2
import numpy as np
from PIL import Image

from .preprocessing import preprocess_image


def _order_points(points: np.ndarray) -> np.ndarray:
    """
    Order 4 points as:
    top-left, top-right, bottom-right, bottom-left.
    """
    points = points.astype("float32")

    rect = np.zeros((4, 2), dtype="float32")

    sums = points.sum(axis=1)
    diffs = np.diff(points, axis=1).reshape(-1)

    rect[0] = points[np.argmin(sums)]   # top-left
    rect[2] = points[np.argmax(sums)]   # bottom-right
    rect[1] = points[np.argmin(diffs)]  # top-right
    rect[3] = points[np.argmax(diffs)]  # bottom-left

    return rect


def _four_point_transform(
    image: np.ndarray,
    points: np.ndarray,
) -> np.ndarray:
    """
    Perspective-correct a quadrilateral region.
    """
    rect = _order_points(points)

    tl, tr, br, bl = rect

    width_a = np.linalg.norm(br - bl)
    width_b = np.linalg.norm(tr - tl)

    max_width = max(int(width_a), int(width_b))

    height_a = np.linalg.norm(tr - br)
    height_b = np.linalg.norm(tl - bl)

    max_height = max(int(height_a), int(height_b))

    if max_width < 2 or max_height < 2:
        return image

    destination = np.array(
        [
            [0, 0],
            [max_width - 1, 0],
            [max_width - 1, max_height - 1],
            [0, max_height - 1],
        ],
        dtype="float32",
    )

    matrix = cv2.getPerspectiveTransform(
        rect,
        destination,
    )

    warped = cv2.warpPerspective(
        image,
        matrix,
        (max_width, max_height),
    )

    return warped


def _find_sign_contour(
    image_bgr: np.ndarray,
    min_area_ratio: float = 0.08,
    max_area_ratio: float = 0.95,
) -> Optional[np.ndarray]:
    """
    Try to locate the main sign-like rectangle in a full-scene photo.

    The detector prefers:
    - large quadrilateral contours
    - reasonably wide/tall rectangular regions
    - regions that are not almost the entire frame

    Returns a 4-point contour or None.
    """
    height, width = image_bgr.shape[:2]
    image_area = float(height * width)

    gray = cv2.cvtColor(
        image_bgr,
        cv2.COLOR_BGR2GRAY,
    )

    # Blur reduces small texture/noise before edge detection.
    blurred = cv2.GaussianBlur(
        gray,
        (5, 5),
        0,
    )

    edges = cv2.Canny(
        blurred,
        50,
        150,
    )

    # Join broken rectangular edges.
    kernel = cv2.getStructuringElement(
        cv2.MORPH_RECT,
        (5, 5),
    )

    edges = cv2.morphologyEx(
        edges,
        cv2.MORPH_CLOSE,
        kernel,
        iterations=2,
    )

    contours, _ = cv2.findContours(
        edges,
        cv2.RETR_LIST,
        cv2.CHAIN_APPROX_SIMPLE,
    )

    contours = sorted(
        contours,
        key=cv2.contourArea,
        reverse=True,
    )

    candidates = []

    for contour in contours[:50]:
        area = cv2.contourArea(contour)

        if area <= 0:
            continue

        area_ratio = area / image_area

        if area_ratio < min_area_ratio:
            continue

        if area_ratio > max_area_ratio:
            continue

        perimeter = cv2.arcLength(
            contour,
            True,
        )

        approximation = cv2.approxPolyDP(
            contour,
            0.02 * perimeter,
            True,
        )

        if len(approximation) != 4:
            continue

        if not cv2.isContourConvex(approximation):
            continue

        x, y, w, h = cv2.boundingRect(approximation)

        if h == 0 or w == 0:
            continue

        aspect_ratio = w / h

        # Allow portrait and landscape signs, but reject
        # extremely thin lines / strange shapes.
        if not (0.35 <= aspect_ratio <= 5.0):
            continue

        rectangularity = area / float(w * h)

        # Score larger, more rectangular candidates higher.
        score = (
            area_ratio * 0.75
            + rectangularity * 0.25
        )

        candidates.append(
            (
                score,
                approximation.reshape(4, 2),
            )
        )

    if not candidates:
        return None

    candidates.sort(
        key=lambda item: item[0],
        reverse=True,
    )

    return candidates[0][1]


def extract_sign_region(
    image: Image.Image,
) -> Tuple[Image.Image, bool]:
    """
    Attempt to isolate and perspective-correct the main signage region.

    Returns:
        (cropped_image, detected)

    If no reliable sign rectangle is found, the original image is returned
    and detected=False.
    """
    rgb = image.convert("RGB")

    image_rgb = np.array(rgb)

    image_bgr = cv2.cvtColor(
        image_rgb,
        cv2.COLOR_RGB2BGR,
    )

    contour = _find_sign_contour(
        image_bgr,
    )

    if contour is None:
        return rgb, False

    warped_bgr = _four_point_transform(
        image_bgr,
        contour,
    )

    warped_rgb = cv2.cvtColor(
        warped_bgr,
        cv2.COLOR_BGR2RGB,
    )

    cropped = Image.fromarray(
        warped_rgb,
    )

    return cropped, True


def preprocess_signage_image(
    image: Image.Image,
) -> Image.Image:
    """
    Experimental signage-specific OCR preprocessing.

    Pipeline:
        full photo
        -> detect main sign rectangle
        -> crop / perspective-correct sign
        -> reuse existing bisayaON preprocess_image()

    If sign detection fails, it safely falls back to the
    original full image and still applies the existing
    bisayaON preprocessing pipeline.
    """
    sign_region, detected = extract_sign_region(
        image,
    )

    processed = preprocess_image(
        sign_region,
    )

    return processed


def preprocess_signage_image_with_status(
    image: Image.Image,
) -> Tuple[Image.Image, bool]:
    """
    Same as preprocess_signage_image(), but also reports whether
    a sign rectangle was detected.

    Useful for evaluation/debugging.
    """
    sign_region, detected = extract_sign_region(
        image,
    )

    processed = preprocess_image(
        sign_region,
    )

    return processed, detected
