# differs: typed dynamic
# ints come back as floats, without a warning
import colorsys
print(colorsys.rgb_to_hsv(1, 0, 0), colorsys.hsv_to_rgb(0, 0, 1), colorsys.rgb_to_hls(1, 1, 1), colorsys.rgb_to_yiq(1, 1, 1))
print(colorsys.hls_to_rgb(0, 1, 0), colorsys.yiq_to_rgb(1, 0, 0))
