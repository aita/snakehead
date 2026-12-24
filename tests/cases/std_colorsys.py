# colorsys, against CPython.
import colorsys

values = [0.0, 0.1, 0.25, 1 / 3, 0.5, 0.75, 0.9999, 1.0, 1.5, -0.25]
for a in values:
    for b in values:
        for c in values:
            out = [colorsys.rgb_to_yiq(a, b, c), colorsys.yiq_to_rgb(a, b, c), colorsys.hls_to_rgb(a, b, c),
                   colorsys.hsv_to_rgb(a, b, c)]
            if a >= 0 and b >= 0 and c >= 0 and max(a, b, c) <= 1.0:
                out.append(colorsys.rgb_to_hls(a, b, c))
                out.append(colorsys.rgb_to_hsv(a, b, c))
            print(out)
print(colorsys.rgb_to_hsv(1.0, 0.0, 0.0), colorsys.hsv_to_rgb(2.0, 1.0, 1.0))
