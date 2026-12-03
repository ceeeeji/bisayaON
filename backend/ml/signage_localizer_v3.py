from __future__ import annotations

from typing import List, Optional, Tuple

import cv2
import numpy as np
from PIL import Image

from .preprocessing import preprocess_image


# Broad enough for distant / angled signs, but selection is now
# driven mainly by text evidence rather than raw rectangle size.
MIN_QUAD_AREA_RATIO = 0.008
MAX_QUAD_AREA_RATIO = 0.97
MIN_QUAD_SCORE = 0.42
QUAD_EXPANSION = 0.12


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


def _expand_quad(
    points: np.ndarray,
    image_shape,
    expansion: float = QUAD_EXPANSION,
) -> np.ndarray:
    """
    Expand a detected quadrilateral around its center so text close
    to the sign boundary is less likely to be cut off.
    """
    points = points.astype("float32")

    center = points.mean(axis=0)

    expanded = center + (
        points - center
    ) * (1.0 + expansion)

    h, w = image_shape[:2]

    expanded[:, 0] = np.clip(
        expanded[:, 0],
        0,
        w - 1,
    )

    expanded[:, 1] = np.clip(
        expanded[:, 1],
        0,
        h - 1,
    )

    return expanded.astype("float32")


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

    max_width = max(
        int(width_a),
        int(width_b),
    )

    max_height = max(
        int(height_a),
        int(height_b),
    )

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


def _text_component_analysis(
    candidate_bgr: np.ndarray,
):
    """
    Analyze whether a region looks like text-bearing signage.

    The score rewards multiple character-like components spread across
    a useful area, while penalizing blank rectangles and highly cluttered
    scene crops.
    """
    if candidate_bgr.size == 0:
        return {
            "score": 0.0,
            "component_count": 0,
            "coverage": 0.0,
            "edge_density": 0.0,
            "balance": 0.0,
        }

    gray = cv2.cvtColor(
        candidate_bgr,
        cv2.COLOR_BGR2GRAY,
    )

    h, w = gray.shape[:2]

    if h < 20 or w < 20:
        return {
            "score": 0.0,
            "component_count": 0,
            "coverage": 0.0,
            "edge_density": 0.0,
            "balance": 0.0,
        }

    blurred = cv2.GaussianBlur(
        gray,
        (3, 3),
        0,
    )

    edges = cv2.Canny(
        blurred,
        35,
        140,
    )

    edge_density = (
        np.count_nonzero(edges)
        / float(edges.size)
    )

    # Moderate edge density is useful; extremely noisy crops are penalized.
    if edge_density < 0.015:
        edge_score = edge_density / 0.015
    elif edge_density <= 0.20:
        edge_score = 1.0
    else:
        edge_score = max(
            0.0,
            1.0 - (
                edge_density - 0.20
            ) / 0.25,
        )

    binary = cv2.adaptiveThreshold(
        gray,
        255,
        cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
        cv2.THRESH_BINARY_INV,
        31,
        11,
    )

    count, _, stats, centroids = (
        cv2.connectedComponentsWithStats(
            binary,
            connectivity=8,
        )
    )

    area = float(h * w)

    component_centers = []
    component_boxes = []

    for i in range(1, count):
        x, y, cw, ch, component_area = stats[i]

        if component_area <= 0:
            continue

        area_ratio = component_area / area
        width_ratio = cw / float(w)
        height_ratio = ch / float(h)

        # Character / short-stroke-like component limits.
        if not (
            0.00002 <= area_ratio <= 0.055
        ):
            continue

        if not (
            0.0015 <= width_ratio <= 0.32
        ):
            continue

        if not (
            0.006 <= height_ratio <= 0.42
        ):
            continue

        aspect = cw / float(max(ch, 1))

        if not (
            0.06 <= aspect <= 10.0
        ):
            continue

        cx, cy = centroids[i]

        component_centers.append(
            (cx, cy)
        )

        component_boxes.append(
            (x, y, cw, ch)
        )

    component_count = len(
        component_centers
    )

    if component_count == 0:
        return {
            "score": 0.0,
            "component_count": 0,
            "coverage": 0.0,
            "edge_density": edge_density,
            "balance": 0.0,
        }

    xs = [
        center[0]
        for center in component_centers
    ]

    ys = [
        center[1]
        for center in component_centers
    ]

    x_span = (
        max(xs) - min(xs)
    ) / float(max(w, 1))

    y_span = (
        max(ys) - min(ys)
    ) / float(max(h, 1))

    # Text on real signage may be one line or multiple lines.
    # Horizontal spread matters more than vertical spread.
    coverage = min(
        1.0,
        0.75 * x_span
        + 0.25 * min(
            y_span * 2.0,
            1.0,
        ),
    )

    # Measure whether text-like components are distributed rather than
    # concentrated into one tiny corner / pictogram.
    x_bins = np.zeros(4, dtype=np.int32)
    y_bins = np.zeros(3, dtype=np.int32)

    for cx, cy in component_centers:
        xb = min(
            int((cx / max(w, 1)) * 4),
            3,
        )

        yb = min(
            int((cy / max(h, 1)) * 3),
            2,
        )

        x_bins[xb] += 1
        y_bins[yb] += 1

    occupied_x = (
        np.count_nonzero(x_bins)
        / 4.0
    )

    occupied_y = (
        np.count_nonzero(y_bins)
        / 3.0
    )

    balance = (
        0.70 * occupied_x
        + 0.30 * occupied_y
    )

    # Reward enough text evidence but cap it so clutter does not win
    # simply by containing hundreds of tiny components.
    component_score = min(
        component_count / 16.0,
        1.0,
    )

    clutter_penalty = 0.0

    if component_count > 180:
        clutter_penalty += min(
            (component_count - 180) / 240.0,
            0.35,
        )

    if edge_density > 0.32:
        clutter_penalty += min(
            (edge_density - 0.32) / 0.25,
            0.35,
        )

    score = (
        0.38 * component_score
        + 0.24 * coverage
        + 0.20 * balance
        + 0.18 * edge_score
        - clutter_penalty
    )

    return {
        "score": max(
            0.0,
            min(score, 1.0),
        ),
        "component_count": component_count,
        "coverage": coverage,
        "edge_density": edge_density,
        "balance": balance,
    }


def _rectangularity(
    contour: np.ndarray,
) -> float:
    area = cv2.contourArea(
        contour
    )

    if area <= 0:
        return 0.0

    rect = cv2.minAreaRect(
        contour
    )

    rw, rh = rect[1]

    rect_area = rw * rh

    if rect_area <= 0:
        return 0.0

    return min(
        area / rect_area,
        1.0,
    )


def _bounding_iou(
    a: np.ndarray,
    b: np.ndarray,
) -> float:
    ax, ay, aw, ah = cv2.boundingRect(
        a.astype(np.int32)
    )

    bx, by, bw, bh = cv2.boundingRect(
        b.astype(np.int32)
    )

    x1 = max(ax, bx)
    y1 = max(ay, by)
    x2 = min(ax + aw, bx + bw)
    y2 = min(ay + ah, by + bh)

    intersection = (
        max(0, x2 - x1)
        * max(0, y2 - y1)
    )

    union = (
        aw * ah
        + bw * bh
        - intersection
    )

    if union <= 0:
        return 0.0

    return intersection / float(
        union
    )


def _collect_quad_candidates(
    image_bgr: np.ndarray,
) -> List[np.ndarray]:
    h, w = image_bgr.shape[:2]

    image_area = float(
        h * w
    )

    gray = cv2.cvtColor(
        image_bgr,
        cv2.COLOR_BGR2GRAY,
    )

    gray = cv2.createCLAHE(
        clipLimit=2.0,
        tileGridSize=(8, 8),
    ).apply(gray)

    blurred = cv2.GaussianBlur(
        gray,
        (5, 5),
        0,
    )

    maps = []

    for low, high in [
        (20, 65),
        (30, 95),
        (45, 135),
        (65, 190),
        (90, 230),
    ]:
        edges = cv2.Canny(
            blurred,
            low,
            high,
        )

        edges = cv2.morphologyEx(
            edges,
            cv2.MORPH_CLOSE,
            cv2.getStructuringElement(
                cv2.MORPH_RECT,
                (5, 5),
            ),
            iterations=2,
        )

        maps.append(
            edges
        )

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

    maps.append(
        adaptive
    )

    candidates: List[np.ndarray] = []

    for edge_map in maps:
        contours, _ = cv2.findContours(
            edge_map,
            cv2.RETR_LIST,
            cv2.CHAIN_APPROX_SIMPLE,
        )

        contours = sorted(
            contours,
            key=cv2.contourArea,
            reverse=True,
        )[:160]

        for contour in contours:
            area = cv2.contourArea(
                contour
            )

            if area <= 0:
                continue

            area_ratio = (
                area
                / image_area
            )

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

            for epsilon in (
                0.012,
                0.017,
                0.022,
                0.030,
                0.040,
            ):
                approximation = (
                    cv2.approxPolyDP(
                        contour,
                        epsilon * perimeter,
                        True,
                    )
                )

                if len(
                    approximation
                ) != 4:
                    continue

                if not cv2.isContourConvex(
                    approximation
                ):
                    continue

                quad = approximation.reshape(
                    4,
                    2,
                )

                x, y, bw, bh = (
                    cv2.boundingRect(
                        quad.astype(
                            np.int32
                        )
                    )
                )

                if bw < 22 or bh < 16:
                    continue

                aspect = (
                    bw
                    / float(
                        max(bh, 1)
                    )
                )

                if not (
                    0.18
                    <= aspect
                    <= 8.0
                ):
                    continue

                duplicate = any(
                    _bounding_iou(
                        quad,
                        existing,
                    ) > 0.90
                    for existing
                    in candidates
                )

                if duplicate:
                    break

                candidates.append(
                    quad
                )

                break

    return candidates


def _choose_best_quad(
    image_bgr: np.ndarray,
    candidates: List[np.ndarray],
) -> Tuple[
    Optional[np.ndarray],
    float,
]:
    h, w = image_bgr.shape[:2]

    image_area = float(
        h * w
    )

    best_quad = None
    best_score = 0.0

    for quad in candidates:
        expanded = _expand_quad(
            quad,
            image_bgr.shape,
            expansion=QUAD_EXPANSION,
        )

        warped = _four_point_transform(
            image_bgr,
            expanded,
        )

        analysis = _text_component_analysis(
            warped
        )

        text_score = analysis[
            "score"
        ]

        rect_score = (
            _rectangularity(
                quad.astype(
                    np.float32
                )
            )
        )

        area_ratio = (
            cv2.contourArea(
                quad.astype(
                    np.float32
                )
            )
            / image_area
        )

        # Size is intentionally a weak signal so distant signs can win.
        size_score = min(
            area_ratio / 0.14,
            1.0,
        )

        # Strong text evidence is now the main deciding factor.
        score = (
            0.68 * text_score
            + 0.19 * rect_score
            + 0.13 * size_score
        )

        # Reject large geometric objects that contain little text.
        if (
            analysis[
                "component_count"
            ] < 4
        ):
            score *= 0.45

        if (
            analysis[
                "coverage"
            ] < 0.18
        ):
            score *= 0.65

        if score > best_score:
            best_score = score
            best_quad = expanded

    if best_score < MIN_QUAD_SCORE:
        return None, best_score

    return best_quad, best_score


def _find_text_region(
    image_bgr: np.ndarray,
) -> Optional[
    Tuple[
        int,
        int,
        int,
        int,
    ]
]:
    """
    Borderless-sign fallback.

    Detects multiple text-like line regions and merges nearby ones,
    rather than taking a single tiny high-contrast object.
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

    horizontal_kernel = (
        cv2.getStructuringElement(
            cv2.MORPH_RECT,
            (
                max(
                    11,
                    int(
                        w
                        * 0.022
                    ),
                ),
                max(
                    3,
                    int(
                        h
                        * 0.004
                    ),
                ),
            ),
        )
    )

    connected = cv2.morphologyEx(
        binary,
        cv2.MORPH_CLOSE,
        horizontal_kernel,
        iterations=2,
    )

    contours, _ = cv2.findContours(
        connected,
        cv2.RETR_EXTERNAL,
        cv2.CHAIN_APPROX_SIMPLE,
    )

    boxes = []

    image_area = float(
        h * w
    )

    for contour in contours:
        x, y, bw, bh = (
            cv2.boundingRect(
                contour
            )
        )

        area_ratio = (
            bw * bh
        ) / image_area

        if not (
            0.0015
            <= area_ratio
            <= 0.55
        ):
            continue

        if bw < 22 or bh < 8:
            continue

        crop = image_bgr[
            y:y + bh,
            x:x + bw,
        ]

        analysis = (
            _text_component_analysis(
                crop
            )
        )

        if (
            analysis["score"]
            < 0.30
        ):
            continue

        boxes.append(
            (
                x,
                y,
                bw,
                bh,
                analysis["score"],
            )
        )

    if not boxes:
        return None

    # Start from strongest text region.
    boxes.sort(
        key=lambda item: item[4],
        reverse=True,
    )

    x, y, bw, bh, _ = boxes[0]

    x1 = x
    y1 = y
    x2 = x + bw
    y2 = y + bh

    # Merge nearby text regions so multi-line signage remains intact.
    changed = True

    while changed:
        changed = False

        for bx, by, bbw, bbh, _ in boxes[1:]:
            bx2 = bx + bbw
            by2 = by + bbh

            horizontal_gap = max(
                0,
                max(
                    x1 - bx2,
                    bx - x2,
                ),
            )

            vertical_gap = max(
                0,
                max(
                    y1 - by2,
                    by - y2,
                ),
            )

            if (
                horizontal_gap
                <= max(
                    20,
                    int(
                        w * 0.05
                    ),
                )
                and vertical_gap
                <= max(
                    20,
                    int(
                        h * 0.08
                    ),
                )
            ):
                nx1 = min(
                    x1,
                    bx,
                )

                ny1 = min(
                    y1,
                    by,
                )

                nx2 = max(
                    x2,
                    bx2,
                )

                ny2 = max(
                    y2,
                    by2,
                )

                if (
                    nx1,
                    ny1,
                    nx2,
                    ny2,
                ) != (
                    x1,
                    y1,
                    x2,
                    y2,
                ):
                    x1, y1, x2, y2 = (
                        nx1,
                        ny1,
                        nx2,
                        ny2,
                    )

                    changed = True

    margin_x = max(
        10,
        int(
            (x2 - x1)
            * 0.16
        ),
    )

    margin_y = max(
        10,
        int(
            (y2 - y1)
            * 0.28
        ),
    )

    x1 = max(
        0,
        x1 - margin_x,
    )

    y1 = max(
        0,
        y1 - margin_y,
    )

    x2 = min(
        w,
        x2 + margin_x,
    )

    y2 = min(
        h,
        y2 + margin_y,
    )

    # Avoid accepting a tiny isolated symbol as the entire sign region.
    if (
        (x2 - x1)
        * (y2 - y1)
        < image_area * 0.006
    ):
        return None

    return (
        x1,
        y1,
        x2,
        y2,
    )


def extract_sign_region_v3(
    image: Image.Image,
) -> Tuple[
    Image.Image,
    str,
]:
    """
    General-purpose signage localization experiment.

    Modes:
        quadrilateral - sign-like planar region found
        text_region   - borderless / uncertain sign localized by text
        fallback      - use original full image

    The algorithm does not assume a fixed camera angle, centered sign,
    laptop display, or fixed sign size.
    """
    rgb = image.convert(
        "RGB"
    )

    image_rgb = np.array(
        rgb
    )

    image_bgr = cv2.cvtColor(
        image_rgb,
        cv2.COLOR_RGB2BGR,
    )

    candidates = (
        _collect_quad_candidates(
            image_bgr
        )
    )

    best_quad, _ = (
        _choose_best_quad(
            image_bgr,
            candidates,
        )
    )

    if best_quad is not None:
        warped_bgr = (
            _four_point_transform(
                image_bgr,
                best_quad,
            )
        )

        warped_rgb = cv2.cvtColor(
            warped_bgr,
            cv2.COLOR_BGR2RGB,
        )

        return (
            Image.fromarray(
                warped_rgb
            ),
            "quadrilateral",
        )

    text_region = (
        _find_text_region(
            image_bgr
        )
    )

    if text_region is not None:
        x1, y1, x2, y2 = (
            text_region
        )

        cropped_bgr = image_bgr[
            y1:y2,
            x1:x2,
        ]

        cropped_rgb = cv2.cvtColor(
            cropped_bgr,
            cv2.COLOR_BGR2RGB,
        )

        return (
            Image.fromarray(
                cropped_rgb
            ),
            "text_region",
        )

    return (
        rgb,
        "fallback",
    )


def preprocess_signage_image_v3(
    image: Image.Image,
) -> Image.Image:
    region, _ = (
        extract_sign_region_v3(
            image
        )
    )

    return preprocess_image(
        region
    )


def preprocess_signage_image_v3_with_status(
    image: Image.Image,
) -> Tuple[
    Image.Image,
    str,
]:
    region, mode = (
        extract_sign_region_v3(
            image
        )
    )

    return (
        preprocess_image(
            region
        ),
        mode,
    )
