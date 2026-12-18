"""把 build/icons 中渲染好的 1024px 图标缩放到 Android / iOS 需要的各个尺寸。"""
from pathlib import Path
from PIL import Image

root = Path(__file__).resolve().parent.parent
src = root / 'build' / 'icons'
res = root / 'android' / 'app' / 'src' / 'main' / 'res'

square = Image.open(src / 'square.png').convert('RGBA')
fg = Image.open(src / 'foreground.png').convert('RGBA')
legacy = Image.open(src / 'legacy.png').convert('RGBA')

densities = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
for name, scale in densities.items():
    d = res / f'mipmap-{name}'
    d.mkdir(parents=True, exist_ok=True)
    legacy.resize((round(48 * scale),) * 2, Image.LANCZOS).save(d / 'ic_launcher.png')
    legacy.resize((round(48 * scale),) * 2, Image.LANCZOS).save(d / 'ic_launcher_round.png')
    fg.resize((round(108 * scale),) * 2, Image.LANCZOS).save(d / 'ic_launcher_foreground.png')
    # 启动页中央的标志
    legacy.resize((round(96 * scale),) * 2, Image.LANCZOS).save(d / 'launch_logo.png')

anydpi = res / 'mipmap-anydpi-v26'
anydpi.mkdir(exist_ok=True)
for n in ('ic_launcher', 'ic_launcher_round'):
    (anydpi / f'{n}.xml').write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        '    <monochrome android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        '</adaptive-icon>\n', encoding='utf-8')
(res / 'values' / 'colors.xml').write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
    '    <color name="ic_launcher_background">#F7F4EE</color>\n'
    '    <color name="splash_background">#F7F4EE</color>\n</resources>\n', encoding='utf-8')
(res / 'values-night').mkdir(exist_ok=True)
(res / 'values-night' / 'colors.xml').write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
    '    <color name="splash_background">#0E161E</color>\n</resources>\n', encoding='utf-8')

ios = root / 'ios' / 'Runner' / 'Assets.xcassets' / 'AppIcon.appiconset'
rgb = Image.new('RGB', square.size, (247, 244, 238))
rgb.paste(square, mask=square.split()[3])
for f in ios.glob('*.png'):
    w, _ = Image.open(f).size
    rgb.resize((w, w), Image.LANCZOS).save(f)

li = root / 'ios' / 'Runner' / 'Assets.xcassets' / 'LaunchImage.imageset'
for name, scale in (('LaunchImage.png', 1), ('LaunchImage@2x.png', 2), ('LaunchImage@3x.png', 3)):
    legacy.resize((96 * scale,) * 2, Image.LANCZOS).save(li / name)
print('icons written')
