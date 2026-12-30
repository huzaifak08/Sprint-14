"""Makes the Windows app's icon (taskbar, window, Start menu, installer) from
the rounded logo. After render_brand_test.dart: python3 tool/brand/windows_icon.py
"""
from pathlib import Path

from PIL import Image

root = Path(__file__).resolve().parents[2]
logo = Image.open(root / "assets/icon/icon_android_legacy.png").convert("RGBA")
sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
images = [logo.resize((s, s), Image.Resampling.LANCZOS) for s in sizes]
images[-1].save(
    root / "apps/windows/windows/runner/resources/app_icon.ico",
    sizes=[(s, s) for s in sizes],
    append_images=images[:-1],
)
