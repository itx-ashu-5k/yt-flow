#!/usr/bin/env python3
"""Generate crisp Light/Dark YT Flow PNG assets, adaptive launcher icons, and themed splash logos."""

from collections import deque
from pathlib import Path
from PIL import Image


def extract_dual_tone_icons(src_path: Path) -> tuple[Image.Image, Image.Image]:
    """
    Extract the inner Play+Soundwave+Download glyph from the rounded-white squircle logo.
    Returns (light_icon, dark_icon):
      - light_icon: #09090B ink shape with crisp #FFFFFF inner download glyph
      - dark_icon:  #FFFFFF ink shape with crisp #09090B inner download glyph
    """
    gray = Image.open(src_path).convert("L")
    w, h = gray.size
    px = gray.load()

    # 1. Flood-fill outer black margin from corners
    outside = bytearray(w * h)
    q: deque[tuple[int, int]] = deque()
    for sx, sy in ((0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)):
        if px[sx, sy] < 128:
            outside[sy * w + sx] = 1
            q.append((sx, sy))

    while q:
        x, y = q.popleft()
        for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if 0 <= nx < w and 0 <= ny < h:
                idx = ny * w + nx
                if not outside[idx] and px[nx, ny] < 160:
                    outside[idx] = 1
                    q.append((nx, ny))

    # 2. Flood-fill outer white squircle starting from neighbors of outer black margin
    outer_bg = bytearray(outside)
    wq: deque[tuple[int, int]] = deque()
    for y in range(h):
        for x in range(w):
            if outside[y * w + x]:
                for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
                    if 0 <= nx < w and 0 <= ny < h:
                        nidx = ny * w + nx
                        if not outer_bg[nidx] and px[nx, ny] >= 180:
                            outer_bg[nidx] = 1
                            wq.append((nx, ny))

    while wq:
        x, y = wq.popleft()
        for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if 0 <= nx < w and 0 <= ny < h:
                idx = ny * w + nx
                if not outer_bg[idx] and px[nx, ny] >= 195:
                    outer_bg[idx] = 1
                    wq.append((nx, ny))

    light_img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    dark_img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    l_px = light_img.load()
    d_px = dark_img.load()

    for y in range(h):
        for x in range(w):
            idx = y * w + x
            if outer_bg[idx]:
                continue
            lum = px[x, y]
            # Check if adjacent to outer_bg for smooth outer anti-aliasing
            near_bg = False
            for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
                if 0 <= nx < w and 0 <= ny < h and outer_bg[ny * w + nx]:
                    near_bg = True
                    break

            if near_bg and lum > 80:
                alpha = max(0, min(255, int((235 - lum) * 255 / 155)))
                l_px[x, y] = (9, 9, 11, alpha)
                d_px[x, y] = (255, 255, 255, alpha)
            elif lum >= 145:
                # Enclosed white download glyph inside black triangle
                t = min(255, max(0, int((lum - 85) * 255 / 150)))
                # Blend smoothly from ink to cutout
                li = int(9 + (255 - 9) * t / 255)
                di = int(255 - (255 - 9) * t / 255)
                l_px[x, y] = (li, li, min(255, li + 2), 255)
                d_px[x, y] = (di, di, min(255, di + 2), 255)
            else:
                l_px[x, y] = (9, 9, 11, 255)
                d_px[x, y] = (255, 255, 255, 255)

    bbox = light_img.getbbox()
    if bbox:
        light_img = light_img.crop(bbox)
        dark_img = dark_img.crop(bbox)
    return light_img, dark_img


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

    light_icon, dark_icon = extract_dual_tone_icons(src_logo)

    # Light & Dark PNGs for Flutter UI (preserves inner glyph contrast at compact APK size!)
    fit_centered(light_icon, 384, 0.86).save(
        root / "assets" / "images" / "yt_flow_logo_light.png", "PNG", optimize=True
    )
    fit_centered(dark_icon, 384, 0.86).save(
        root / "assets" / "images" / "yt_flow_logo_dark.png", "PNG", optimize=True
    )

    # System-theme Android Splash icons (drawable vs drawable-night)
    splash_light_dir = res_dir / "drawable"
    splash_light_dir.mkdir(parents=True, exist_ok=True)
    fit_centered(light_icon, 512, 0.86).save(
        splash_light_dir / "ic_splash_logo.png", "PNG"
    )

    splash_dark_dir = res_dir / "drawable-night"
    splash_dark_dir.mkdir(parents=True, exist_ok=True)
    fit_centered(dark_icon, 512, 0.86).save(
        splash_dark_dir / "ic_splash_logo.png", "PNG"
    )

    # Legacy launcher icons (mipmap-*)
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
        icon_img = fit_centered(light_icon, size, 0.72, bg_color=(255, 255, 255, 255))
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
        fit_centered(light_icon, size, 0.56).save(
            out_dir / "ic_launcher_foreground.png", "PNG"
        )

    # Windows multi-resolution app icon (.ico) stored cleanly in windows_installer/
    win_dir = root / "windows_installer"
    win_dir.mkdir(parents=True, exist_ok=True)
    win_base = fit_centered(light_icon, 256, 0.78, bg_color=(255, 255, 255, 255))
    win_base.save(
        win_dir / "yt_flow_icon.ico",
        format="ICO",
        sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )

    print("Generated all Light/Dark YT Flow assets, Android icons, and Windows .ico successfully.")


if __name__ == "__main__":
    main()
