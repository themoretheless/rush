"""outside.py OUT   the driver as a program outside of the library may be written: without the two functions that reach into it"""
import re
import sys

s = open("tests/std/pack/driver.rush", encoding="utf-8").read()
s = re.sub(r"        (15|20) => .*\n", "", s)
s = re.sub(r"fn sha_in_pieces.*?\n}\n", "", s, flags=re.S)
s = re.sub(r"/// The position behind the stream, then its content\nfn inflate_raw.*?\n}\n", "", s, flags=re.S)
open(sys.argv[1], "w", encoding="utf-8").write(s)
