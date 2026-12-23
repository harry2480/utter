#!/usr/bin/env python3
"""utter のアプリアイコン（iOS・macOS の AppIcon）を描き出す。

紺がかった黒地に、白い波形の棒4本と、水色のテキストカーソル（I 字）を並べた絵。
座標は、アーティファクト設計の「アプリアイコン」（一辺 100 の板）に合わせる。
色や形を変えたら、このスクリプトを実行し直して PNG をコミットする。

    python3 scripts/make-app-icon.py

Pillow（`pip install Pillow`）が要る。ビルドでは実行しない（PNG を直接使う）。
"""

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
IOS_ICONSET = ROOT / "Apps/iOS/Resources/Assets.xcassets/AppIcon.appiconset"
MAC_ICONSET = ROOT / "Apps/macOS/Resources/Assets.xcassets/AppIcon.appiconset"

# 描画の解像度。最後に縮小してなめらかにする
CANVAS = 4096
# 明るい紺（左上）から黒（右下）へのグラデーション
BACKGROUND_TOP = (0x23, 0x2A, 0x3A)
BACKGROUND_BOTTOM = (0x0C, 0x0F, 0x16)
# グラデーションの向きのうち横方向の割合（CSS の 145deg にあたる。残りが縦方向）
GRADIENT_HORIZONTAL = 0.412
BAR_COLOR = (0xFF, 0xFF, 0xFF)
CURSOR_COLOR = (0x7D, 0xD3, 0xFC)
# 絵の座標の単位。背景の板の一辺を 100 とする
UNITS = 100
# 波形の棒（左端の x, 高さ）。縦は板の中央にそろえる
BARS = [(17, 18), (29, 38), (41, 54), (53, 32)]
BAR_WIDTH = 8
# カーソルの縦棒と上下の横棒（左, 上, 幅, 高さ）
CURSOR = [(72.3, 23, 5.4, 54), (66, 23, 18, 5.4), (66, 71.6, 18, 5.4)]
# macOS の角丸の板（1024 のうち 824。Apple のテンプレートに合わせる）
MAC_INSET_RATIO = 100 / 1024
MAC_CORNER_RATIO = 0.225
MAC_SIZES = [16, 32, 128, 256, 512]


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def background(size):
    """左上から右下への斜めのグラデーション（縦と横のグラデーションを重ねる）"""
    vertical = Image.new("RGB", (size, size))
    horizontal = Image.new("RGB", (size, size))
    vd, hd = ImageDraw.Draw(vertical), ImageDraw.Draw(horizontal)
    for i in range(size):
        color = lerp(BACKGROUND_TOP, BACKGROUND_BOTTOM, i / (size - 1))
        vd.line([(0, i), (size, i)], fill=color)
        hd.line([(i, 0), (i, size)], fill=color)
    return Image.blend(vertical, horizontal, GRADIENT_HORIZONTAL)


def draw_glyph(draw, origin, plate):
    """波形の棒4本とテキストカーソルを、左上 origin・一辺 plate の板に描く"""
    scale = plate / UNITS

    def pill(x, y, width, height, color):
        box = [origin + v * scale for v in (x, y, x + width, y + height)]
        draw.rounded_rectangle(box, radius=min(width, height) * scale / 2, fill=color)

    for x, height in BARS:
        pill(x, (UNITS - height) / 2, BAR_WIDTH, height, BAR_COLOR)
    for x, y, width, height in CURSOR:
        pill(x, y, width, height, CURSOR_COLOR)


def ios_icon():
    """iOS は正方形・透明なしで渡す（角の丸めは OS が行う）"""
    img = background(CANVAS)
    draw_glyph(ImageDraw.Draw(img), 0, CANVAS)
    return img


def mac_icon():
    """macOS は角丸の板を余白つきで描く（板の外は透明）"""
    img = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    inset = round(CANVAS * MAC_INSET_RATIO)
    plate = CANVAS - 2 * inset
    mask = Image.new("L", (plate, plate), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [0, 0, plate - 1, plate - 1], radius=plate * MAC_CORNER_RATIO, fill=255)
    img.paste(background(plate), (inset, inset), mask)
    draw_glyph(ImageDraw.Draw(img), inset, plate)
    return img


def main():
    IOS_ICONSET.mkdir(parents=True, exist_ok=True)
    MAC_ICONSET.mkdir(parents=True, exist_ok=True)
    ios_icon().resize((1024, 1024), Image.LANCZOS).save(IOS_ICONSET / "icon-1024.png")
    mac = mac_icon()
    for size in MAC_SIZES:
        for scale in (1, 2):
            pixels = size * scale
            name = f"icon-{size}{'@2x' if scale == 2 else ''}.png"
            mac.resize((pixels, pixels), Image.LANCZOS).save(MAC_ICONSET / name)


if __name__ == "__main__":
    main()
