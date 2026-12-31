"""Makes the Microsoft Store version's icons and its listing's logo from the
rounded logo. After render_brand_test.dart: python3 tool/brand/store_icons.py
"""
from pathlib import Path

from PIL import Image

root = Path(__file__).resolve().parents[2]
store = root / "apps/windows/store"
logo = Image.open(root / "assets/icon/icon_android_legacy.png").convert("RGBA")
logo = logo.crop(logo.getbbox())


def save(name, side, part=1.0):
    """The logo as wide as [part] of a transparent square."""
    inner = round(side * part)
    small = logo.resize((inner, inner), Image.Resampling.LANCZOS)
    picture = Image.new("RGBA", (side, side))
    picture.paste(small, ((side - inner) // 2,) * 2)
    picture.save(store / name)


for scale, factor in [("", 1), (".scale-200", 2)]:
    save(f"assets/StoreLogo{scale}.png", 50 * factor)
    save(f"assets/Square44x44Logo{scale}.png", 44 * factor)
    save(f"assets/Square150x150Logo{scale}.png", 150 * factor, 0.6)
# Without a square behind them, for the taskbar.
for side in [16, 24, 32, 48, 256]:
    for kind in ["", "_altform-unplated", "_altform-lightunplated"]:
        save(f"assets/Square44x44Logo.targetsize-{side}{kind}.png", side)
save("pictures/logo-300.png", 300)
