#!/usr/bin/env python3
"""Generate transparent YT Flow PNG assets and Android adaptive/legacy launcher icons."""

from pathlib import Path
from PIL import Image


def extract_crisp_alpha_logo(src_path: Path) -> Image.Image:
    gray = Image.open(src_path).convert("L")
    w, h = gray.size
    rgba = Image.new("RGBA", (w, h), (10, 10, 10, 0))
    src_px = gray.load()
    dst_px = rgba.load()

    for y in range(h):
        for x in range(w):
            lum = src_px[x, y]
            if lum >= 242:
                alpha = 0
            elif lum <= 85:
                alpha = 255
            else:
                alpha = int((242 - lum) * 255 / (242 - 85))
            dst_px[x, y] = (10, 10, 10, alpha)

    bbox = rgba.getbbox()
    if bbox:
        rgba = rgba.crop(bbox)
    return rgba


def split_upper_mark(full_logo: Image.Image) -> Image.Image:
    """Extract the upper YT+download mark separately from the 'YT Flow' wordmark."""
    w, h = full_logo.size
    alpha = full_logo.getchannel("A")
    px = alpha.load()

    bands: list[tuple[int, int]] = []
    in_band = False
    start = 0
    for y in range(h):
        has_ink = any(px[x, y] > 24 for x in range(w))
        if has_ink and not in_band:
            start = y
            in_band = True
        elif not has_ink and in_band:
            bands.append((start, y - 1))
            in_band = False
    if in_band:
        bands.append((start, h - 1))

    # The first major ink band (height >= 25% of image) is the YT + download icon mark.
    split_y = int(h * 0.61)
    for b_start, b_end in bands:
        if (b_end - b_start) >= int(h * 0.25):
            split_y = b_end + 1
            break

    mark = full_logo.crop((0, 0, w, split_y))
    bbox = mark.getbbox()
    return mark.crop(bbox) if bbox else mark


def fit_centered(
    logo: Image.Image,
    canvas_size: int,
    fill_ratio: float,
    bg_color: tuple[int, int, int, int] = (0, 0, 0, 0),
) -> Image.Image:
    canvas = Image.new("RGBA", (canvas_size, canvas_size), bg_color)
    target = int(round(canvas_size * fill_ratio))
    w, h = logo.size
    scale = min(target / w, target / h)
    nw, nh = max(1, int(round(w * scale))), max(1, int(round(h * scale)))
    resized = logo.resize((nw, nh), Image.Resampling.LANCZOS)
    ox = (canvas_size - nw) // 2
    oy = (canvas_size - nh) // 2
    canvas.paste(resized, (ox, oy), resized)
    return canvas


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    src_logo = root / "assets" / "images" / "yt_flow_logo.jpg"
    res_dir = root / "android" / "app" / "src" / "main" / "res"

    full_logo = extract_crisp_alpha_logo(src_logo)
    mark_logo = split_upper_mark(full_logo)

    # Transparent PNGs for Flutter UI (Light/Dark tintable via BlendMode.srcIn)
    fit_centered(full_logo, 1024, 0.86).save(
        root / "assets" / "images" / "yt_flow_logo.png", "PNG"
    )
    fit_centered(mark_logo, 1024, 0.84).save(
        root / "assets" / "images" / "yt_flow_mark.png", "PNG"
    )

    # Android Splash icon (full crisp logo)
    splash_dir = res_dir / "drawable"
    splash_dir.mkdir(parents=True, exist_ok=True)
    fit_centered(full_logo, 512, 0.84).save(splash_dir / "ic_splash_logo.png", "PNG")

    # Legacy launcher icons (mipmap-*) using compact YT mark
    mipmap_sizes = {
        "mdpi": 48,
        "hdpi": 72,
        "xhdpi": 96,
        "xxhdpi": 144,
        "xxxhdpi": 192,
    }
    for density, size in mipmap_sizes.items():
        out_dir = res_dir / f"mipmap-{density}"
        out_dir.mkdir(parents=True, exist_ok=True)
        icon_img = fit_centered(mark_logo, size, 0.72, bg_color=(255, 255, 255, 255))
        icon_img.save(out_dir / "ic_launcher.png", "PNG")
        icon_img.save(out_dir / "ic_launcher_round.png", "PNG")

    # Adaptive foreground icons (drawable-*) with safe-zone margin
    fg_sizes = {
        "mdpi": 108,
        "hdpi": 162,
        "xhdpi": 216,
        "xxhdpi": 324,
        "xxxhdpi": 432,
    }
    for density, size in fg_sizes.items():
        out_dir = res_dir / f"drawable-{density}"
        out_dir.mkdir(parents=True, exist_ok=True)
        fit_centered(mark_logo, size, 0.60).save(
            out_dir / "ic_launcher_foreground.png", "PNG"
        )

    print("Generated all YT Flow PNG assets and Android icons successfully.")


if __name__ == "__main__":
    main()
