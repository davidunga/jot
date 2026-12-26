"""Lays the two README screenshots over each other, the code behind.

Usage: screenshot-both.py <behind.png> <front.png> <out.png>   (needs Pillow)
"""
import sys
from PIL import Image

OFFSET = (480, 150)  # in pixels, at 2x

behind, front = (Image.open(path).convert("RGBA") for path in sys.argv[1:3])
size = tuple(max(b, f + o) for b, f, o in zip(behind.size, front.size, OFFSET))
both = Image.new("RGBA", size)
both.alpha_composite(behind)
both.alpha_composite(front, OFFSET)
both.save(sys.argv[3], optimize=True)
