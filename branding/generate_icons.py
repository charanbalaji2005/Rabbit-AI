"""Render the Rabbit AI brand mark (same geometry as RabbitMarkPainter in app/lib/widgets/common.dart)."""
import math
import sys
from PIL import Image, ImageDraw, ImageFilter

INK = (17, 17, 19, 255)
FILL = (255, 255, 255, 255)
SS = 4  # supersampling


def ellipse_poly(cx, cy, a, b, rot, n=180):
    cr, sr = math.cos(rot), math.sin(rot)
    return [(cx + a * math.cos(t) * cr - b * math.sin(t) * sr, cy + a * math.cos(t) * sr + b * math.sin(t) * cr)
            for t in (2 * math.pi * i / n for i in range(n))]


def draw_mark(img, ox, oy, w, sparkle=True):
    d = ImageDraw.Draw(img)
    sw = w * 0.055
    P = lambda x, y: (ox + x * w, oy + y * w)

    # Ears (behind the head), tilted outward.
    for ex, rot in ((0.385, -0.22), (0.615, 0.22)):
        cx, cy = P(ex, 0.30)
        a, b = w * 0.085, w * 0.215
        d.polygon(ellipse_poly(cx, cy, a + sw / 2, b + sw / 2, rot), fill=INK)
        d.polygon(ellipse_poly(cx, cy, a - sw / 2, b - sw / 2, rot), fill=FILL)
        # Inner ear: soft grey, no outline.
        icx, icy = cx + math.sin(rot) * -b * 0.10, cy + b * 0.10
        d.polygon(ellipse_poly(icx, icy, a * 0.40, b * 0.62, rot), fill=(226, 224, 222, 255))

    # Head.
    hx, hy = P(0.5, 0.635)
    r = w * 0.275
    d.ellipse([hx - r - sw / 2, hy - r - sw / 2, hx + r + sw / 2, hy + r + sw / 2], fill=INK)
    ri = r - sw / 2
    d.ellipse([hx - ri, hy - ri, hx + ri, hy + ri], fill=FILL)

    # Halftone shading toward the lower right, clipped to the head.
    step = r * 0.17
    y = hy - r
    while y <= hy + r:
        x = hx - r
        while x <= hx + r:
            t = ((x - hx) + (y - hy)) / (2 * r) + 0.15
            if t > 0.25:
                dr = step * 0.42 * min(max(t - 0.25, 0), 1)
                if math.hypot(x - hx, y - hy) + dr < ri - sw * 0.3:
                    d.ellipse([x - dr, y - dr, x + dr, y + dr], fill=(17, 17, 19, 217))
            x += step
        y += step

    # Face: eyes, nose, smile.
    for dx in (-0.36, 0.36):
        ex, ey = hx + r * dx, hy - r * 0.10
        d.ellipse([ex - r * 0.085, ey - r * 0.13, ex + r * 0.085, ey + r * 0.13], fill=INK)
    nx, ny = hx, hy + r * 0.12
    d.polygon([(nx - r * 0.11, ny - r * 0.06), (nx + r * 0.11, ny - r * 0.06), (nx, ny + r * 0.07)], fill=INK)
    d.ellipse([nx - r * 0.11, ny - r * 0.09, nx + r * 0.11, ny + r * 0.0], fill=INK)
    msw = w * 0.026
    for side in (-1, 1):  # rabbit "w" mouth: two small arcs under the nose
        mcx = nx + side * r * 0.11
        rr = r * 0.11
        box = [mcx - rr, ny + r * 0.05 - rr, mcx + rr, ny + r * 0.05 + rr]
        d.arc(box, 20, 160, fill=INK, width=int(msw))
        for ang in (20, 160):
            px, py = mcx + rr * math.cos(math.radians(ang)) - msw * 0.0, ny + r * 0.05 + rr * math.sin(math.radians(ang))
            # round caps (pull inward by half the stroke)
            k = (rr - msw / 2) / rr
            px, py = mcx + (px - mcx) * k, ny + r * 0.05 + (py - ny - r * 0.05) * k
            d.ellipse([px - msw / 2, py - msw / 2, px + msw / 2, py + msw / 2], fill=INK)

    if sparkle:
        sx, sy = P(0.86, 0.17)
        k = w * 0.085
        pts = []
        for i in range(4):
            a0 = -math.pi / 2 + i * math.pi / 2
            tip = (sx + k * math.cos(a0), sy + k * math.sin(a0))
            mid = a0 + math.pi / 4
            pts += [tip]
            # concave side: quadratic-ish approximation
            for j in range(1, 8):
                t = j / 8
                p0 = tip
                p2 = (sx + k * math.cos(a0 + math.pi / 2), sy + k * math.sin(a0 + math.pi / 2))
                c = (sx + k * 0.15 * math.sqrt(2) * math.cos(mid), sy + k * 0.15 * math.sqrt(2) * math.sin(mid))
                pts.append(((1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * c[0] + t * t * p2[0],
                            (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * c[1] + t * t * p2[1]))
        d.polygon(pts, fill=INK)
        for (x, y, rr) in ((0.93, 0.36, 0.018), (0.74, 0.07, 0.014)):
            cx, cy = P(x, y)
            d.ellipse([cx - rr * w, cy - rr * w, cx + rr * w, cy + rr * w], fill=INK)


def background(size):
    bg = Image.new("RGBA", (size, size), (249, 249, 248, 255))
    glow = Image.new("RGBA", (size, size), (249, 249, 248, 0))
    gd = ImageDraw.Draw(glow)
    c = size / 2
    gd.ellipse([c - size * 0.33, c - size * 0.33, c + size * 0.33, c + size * 0.33], fill=(206, 238, 232, 170))
    gd.ellipse([c - size * 0.18, c - size * 0.22, c + size * 0.22, c + size * 0.18], fill=(220, 224, 248, 140))
    glow = glow.filter(ImageFilter.GaussianBlur(size * 0.12))
    return Image.alpha_composite(bg, glow)


def render(size, scale, bg=True, sparkle=True):
    big = size * SS
    img = background(big) if bg else Image.new("RGBA", (big, big), (0, 0, 0, 0))
    w = big * scale
    draw_mark(img, (big - w) / 2, (big - w) / 2 + big * 0.01, w, sparkle)
    return img.resize((size, size), Image.LANCZOS)


def install(app, branding):
    """Write app assets, Android launcher icons, and store/OAuth logos."""
    import os
    os.makedirs(branding, exist_ok=True)
    render(1024, 0.80).convert("RGB").save(f"{app}/assets/icon/icon.png")
    # flutter_launcher_icons wraps this in a 16% inset, which already keeps it in the safe zone.
    render(1024, 0.80, bg=False).save(f"{app}/assets/icon/icon_foreground.png")
    res = f"{app}/android/app/src/main/res"
    for dpi, launcher, fg in (("mdpi", 48, 108), ("hdpi", 72, 162), ("xhdpi", 96, 216), ("xxhdpi", 144, 324), ("xxxhdpi", 192, 432)):
        render(launcher, 0.80).convert("RGB").save(f"{res}/mipmap-{dpi}/ic_launcher.png")
        render(fg, 0.80, bg=False).save(f"{res}/drawable-{dpi}/ic_launcher_foreground.png")
    render(512, 0.80).convert("RGB").save(f"{branding}/rabbit-ai-logo-512.png")   # Play Store icon
    render(120, 0.80).convert("RGB").save(f"{branding}/rabbit-ai-logo-120.png")   # Google OAuth consent screen
    render(1024, 0.80, bg=False).save(f"{branding}/rabbit-ai-mark-transparent.png")


if __name__ == "__main__":
    # Run from the app/ folder: python branding/generate_icons.py
    install(".", "branding")
