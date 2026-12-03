from __future__ import annotations

from typing import List, Optional, Tuple

import cv2
import numpy as np
from PIL import Image

from .preprocessing import preprocess_image


# Detection settings are intentionally broad so this does not assume
# a fixed camera angle, centered sign, or a sign that fills the frame.
MIN_QUAD_AREA_RATIO = 0.015
MAX_QUAD_AREA_RATIO = 0.97
MIN_QUAD_SCORE = 0.34


def _order_points(points: np.ndarray) -> np.ndarray:
    points = points.astype("float32")
    rect = np.zeros((4, 2), dtype="float32")

    sums = points.sum(axis=1)
    diffs = np.diff(points, axis=1).reshape(-1)

    rect[0] = points[np.argmin(sums)]
    rect[2] = points[np.argmax(sums)]
    rect[1] = points[np.argmin(diffs)]
    rect[3] = points[np.argmax(diffs)]

    return rect


def _four_point_transform(
    image: np.ndarray,
    points: np.ndarray,
) -> np.ndarray:
    rect = _order_points(points)
    tl, tr, br, bl = rect

    width_a = np.linalg.norm(br - bl)
    width_b = np.linalg.norm(tr - tl)
    height_a = np.linalg.norm(tr - br)
    height_b = np.linalg.norm(tl - bl)

    max_width = max(int(width_a), int(width_b))
    max_height = max(int(height_a), int(height_b))

    if max_width < 8 or max_height < 8:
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

    return cv2.warpPerspective(
        image,
        matrix,
        (max_width, max_height),
        flags=cv2.INTER_CUBIC,
        borderMode=cv2.BORDER_REPLICATE,
    )


def _candidate_text_score(candidate_bgr: np.ndarray) -> float:
    """
    Estimate whether a candidate contains text-like detail.

    This is NOT OCR and does not use ground truth. It looks for a useful
    amount of edges and character-sized connected components so large
    pictograms/blank rectangles are less likely to win.
    """
    if candidate_bgr.size == 0:
        return 0.0

    gray = cv2.cvtColor(
        candidate_bgr,
        cv2.COLOR_BGR2GRAY,
    )

    h, w = gray.shape[:2]

    if h < 20 or w < 20:
        return 0.0

    # Edge density: useful text usually creates many short edges,
    # while a blank panel creates very few.
    edges = cv2.Canny(
        cv2.GaussianBlur(gray, (3, 3), 0),
        40,
        140,
    )

    edge_density = np.count_nonzero(edges) / float(edges.size)

    # Reward a moderate edge density, not an extremely noisy crop.
    if edge_density <= 0.0:
        edge_score = 0.0
    elif edge_density < 0.025:
        edge_score = edge_density / 0.025
    elif edge_density <= 0.22:
        edge_score = 1.0
    else:
        edge_score = max(
            0.0,
            1.0 - (edge_density - 0.22) / 0.35,
        )

    binary = cv2.adaptiveThreshold(
        gray,
        255,
        cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
        cv2.THRESH_BINARY_INV,
        31,
        11,
    )

    count, _, stats, _ = cv2.connectedComponentsWithStats(
        binary,
        connectivity=8,
    )

    text_like = 0
    area = float(h * w)

    for i in range(1, count):
        x, y, cw, ch, component_area = stats[i]

        if component_area <= 0:
            continue

        area_ratio = component_area / area
        width_ratio = cw / float(w)
        height_ratio = ch / float(h)

        if not (0.00003 <= area_ratio <= 0.08):
            continue

        if not (0.002 <= width_ratio <= 0.45):
            continue

        if not (0.008 <= height_ratio <= 0.50):
            continue

        aspect = cw / float(max(ch, 1))

        if not (0.08 <= aspect <= 12.0):
            continue

        text_like += 1

    # A few characters are enough for a short sign; more components
    # increase confidence up to a cap.
    component_score = min(text_like / 18.0, 1.0)

    return (
        0.55 * component_score
        + 0.45 * edge_score
    )


def _rectangularity(
    contour: np.ndarray,
) -> float:
    area = cv2.contourArea(contour)

    if area <= 0:
        return 0.0

    rect = cv2.minAreaRect(contour)
    rw, rh = rect[1]
    rect_area = rw * rh

    if rect_area <= 0:
        return 0.0

    return min(area / rect_area, 1.0)


def _quad_iou(
    a: np.ndarray,
    b: np.ndarray,
) -> float:
    ax, ay, aw, ah = cv2.boundingRect(a.astype(np.int32))
    bx, by, bw, bh = cv2.boundingRect(b.astype(np.int32))

    x1 = max(ax, bx)
    y1 = max(ay, by)
    x2 = min(ax + aw, bx + bw)
    y2 = min(ay + ah, by + bh)

    intersection = max(0, x2 - x1) * max(0, y2 - y1)

    union = aw * ah + bw * bh - intersection

    if union <= 0:
        return 0.0

    return intersection / float(union)


def _collect_quad_candidates(
    image_bgr: np.ndarray,
) -> List[np.ndarray]:
    """
    Search for quadrilaterals using several edge settings.

    Multiple settings improve robustness to glare, low contrast,
    perspective distortion, and different capture distances.
    """
    h, w = image_bgr.shape[:2]
    image_area = float(h * w)

    gray = cv2.cvtColor(
        image_bgr,
        cv2.COLOR_BGR2GRAY,
    )

    blurred = cv2.GaussianBlur(
        gray,
        (5, 5),
        0,
    )

    edge_maps = []

    for low, high in [
        (25, 80),
        (40, 120),
        (60, 180),
        (90, 220),
    ]:
        edges = cv2.Canny(
            blurred,
            low,
            high,
        )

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

        edge_maps.append(edges)

    adaptive = cv2.adaptiveThreshold(
        blurred,
        255,
        cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
        cv2.THRESH_BINARY_INV,
        41,
        9,
    )

    adaptive = cv2.morphologyEx(
        adaptive,
        cv2.MORPH_CLOSE,
        cv2.getStructuringElement(
            cv2.MORPH_RECT,
            (7, 7),
        ),
        iterations=1,
    )

    edge_maps.append(adaptive)

    candidates: List[np.ndarray] = []

    for edge_map in edge_maps:
        contours, _ = cv2.findContours(
            edge_map,
            cv2.RETR_LIST,
            cv2.CHAIN_APPROX_SIMPLE,
        )

        contours = sorted(
            contours,
            key=cv2.contourArea,
            reverse=True,
        )[:120]

        for contour in contours:
            area = cv2.contourArea(contour)

            if area <= 0:
                continue

            area_ratio = area / image_area

            if not (
                MIN_QUAD_AREA_RATIO
                <= area_ratio
                <= MAX_QUAD_AREA_RATIO
            ):
                continue

            perimeter = cv2.arcLength(
                contour,
                True,
            )

            for epsilon in (0.015, 0.020, 0.028, 0.035):
                approximation = cv2.approxPolyDP(
                    contour,
                    epsilon * perimeter,
                    True,
                )

                if len(approximation) != 4:
                    continue

                if not cv2.isContourConvex(approximation):
                    continue

                quad = approximation.reshape(4, 2)

                x, y, bw, bh = cv2.boundingRect(
                    quad.astype(np.int32)
                )

                if bw < 25 or bh < 20:
                    continue

                aspect = bw / float(max(bh, 1))

                # Broad enough for portrait and landscape signs.
                if not (0.22 <= aspect <= 7.0):
                    continue

                if any(
                    _quad_iou(quad, existing) > 0.90
                    for existing in candidates
                ):
                    break

                candidates.append(quad)
                break

    return candidates


def _choose_best_quad(
    image_bgr: np.ndarray,
    candidates: List[np.ndarray],
) -> Tuple[Optional[np.ndarray], float]:
    h, w = image_bgr.shape[:2]
    image_area = float(h * w)

    best_quad = None
    best_score = 0.0

    for quad in candidates:
        area_ratio = (
            cv2.contourArea(
                quad.astype(np.float32)
            )
            / image_area
        )

        warped = _four_point_transform(
            image_bgr,
            quad,
        )

        text_score = _candidate_text_score(
            warped,
        )

        rect_score = _rectangularity(
            quad.astype(np.float32),
        )

        # Small distant signs remain eligible. Size contributes only
        # a limited amount so the biggest object does not automatically win.
        size_score = min(
            area_ratio / 0.18,
            1.0,
        )

        score = (
            0.55 * text_score
            + 0.25 * rect_score
            + 0.20 * size_score
        )

        if score > best_score:
            best_score = score
            best_quad = quad

    if best_score < MIN_QUAD_SCORE:
        return None, best_score

    return best_quad, best_score


def _find_text_region(
    image_bgr: np.ndarray,
) -> Optional[Tuple[int, int, int, int]]:
    """
    Fallback for signs/notices without a clean visible border.

    Finds text-like connected components and groups them into larger
    text blocks. This avoids assuming the sign itself must have a
    detectable rectangle.
    """
    gray = cv2.cvtColor(
        image_bgr,
        cv2.COLOR_BGR2GRAY,
    )

    h, w = gray.shape[:2]

    normalized = cv2.createCLAHE(
        clipLimit=2.0,
        tileGridSize=(8, 8),
    ).apply(gray)

    gradient = cv2.morphologyEx(
        normalized,
        cv2.MORPH_GRADIENT,
        cv2.getStructuringElement(
            cv2.MORPH_RECT,
            (3, 3),
        ),
    )

    _, binary = cv2.threshold(
        gradient,
        0,
        255,
        cv2.THRESH_BINARY
        | cv2.THRESH_OTSU,
    )

    # Join letters into words/lines while keeping separate scene
    # regions from merging too aggressively.
    kernel_w = max(9, int(w * 0.018))
    kernel_h = max(3, int(h * 0.004))

    closed = cv2.morphologyEx(
        binary,
        cv2.MORPH_CLOSE,
        cv2.getStructuringElement(
            cv2.MORPH_RECT,
            (kernel_w, kernel_h),
        ),
        iterations=2,
    )

    contours, _ = cv2.findContours(
        closed,
        cv2.RETR_EXTERNAL,
        cv2.CHAIN_APPROX_SIMPLE,
    )

    candidates = []

    image_area = float(h * w)

    for contour in contours:
        x, y, bw, bh = cv2.boundingRect(contour)
        area_ratio = (bw * bh) / image_area

        if not (0.003 <= area_ratio <= 0.70):
            continue

        if bw < 20 or bh < 10:
            continue

        crop = image_bgr[
            y:y + bh,
            x:x + bw,
        ]

        text_score = _candidate_text_score(crop)

        if text_score < 0.28:
            continue

        size_score = min(
            area_ratio / 0.12,
            1.0,
        )

        score = (
            0.80 * text_score
            + 0.20 * size_score
        )

        candidates.append(
            (score, x, y, bw, bh)
        )

    if not candidates:
        return None

    candidates.sort(
        reverse=True,
        key=lambda item: item[0],
    )

    _, x, y, bw, bh = candidates[0]

    # Add margin so characters near the border are not cut off.
    margin_x = max(8, int(bw * 0.10))
    margin_y = max(8, int(bh * 0.18))

    x1 = max(0, x - margin_x)
    y1 = max(0, y - margin_y)
    x2 = min(w, x + bw + margin_x)
    y2 = min(h, y + bh + margin_y)

    return x1, y1, x2, y2


def extract_sign_region_v2(
    image: Image.Image,
) -> Tuple[Image.Image, str]:
    """
    General signage-region extraction.

    Return modes:
      "quadrilateral" -> a plausible sign boundary was found and
                         perspective-corrected.
      "text_region"   -> no reliable boundary; a text-bearing region
                         was cropped instead.
      "fallback"      -> neither method was reliable; the original
                         full image is retained.

    No assumption is made that the sign is centered, frontal,
    close to the camera, or photographed from a fixed angle.
    """
    rgb = image.convert("RGB")
    image_rgb = np.array(rgb)

    image_bgr = cv2.cvtColor(
        image_rgb,
        cv2.COLOR_RGB2BGR,
    )

    quad_candidates = _collect_quad_candidates(
        image_bgr,
    )

    best_quad, _ = _choose_best_quad(
        image_bgr,
        quad_candidates,
    )

    if best_quad is not None:
        warped_bgr = _four_point_transform(
            image_bgr,
            best_quad,
        )

        warped_rgb = cv2.cvtColor(
            warped_bgr,
            cv2.COLOR_BGR2RGB,
        )

        return (
            Image.fromarray(warped_rgb),
            "quadrilateral",
        )

    text_region = _find_text_region(
        image_bgr,
    )

    if text_region is not None:
        x1, y1, x2, y2 = text_region

        cropped_bgr = image_bgr[
            y1:y2,
            x1:x2,
        ]

        cropped_rgb = cv2.cvtColor(
            cropped_bgr,
            cv2.COLOR_BGR2RGB,
        )

        return (
            Image.fromarray(cropped_rgb),
            "text_region",
        )

    return rgb, "fallback"


def preprocess_signage_image_v2(
    image: Image.Image,
) -> Image.Image:
    """
    Experimental v2 signage preprocessing.

    1. Try sign-boundary detection + perspective correction.
    2. If no reliable sign boundary exists, try text-region cropping.
    3. Otherwise use the full original image.
    4. In every case, finish with the existing bisayaON
       preprocess_image() cleanup.
    """
    region, _ = extract_sign_region_v2(
        image,
    )

    return preprocess_image(
        region,
    )


def preprocess_signage_image_v2_with_status(
    image: Image.Image,
) -> Tuple[Image.Image, str]:
    region, mode = extract_sign_region_v2(
        image,
    )

    return (
        preprocess_image(region),
        mode,
    )
