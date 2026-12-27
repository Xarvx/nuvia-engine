# Makes the .ogg files of tests/fixtures (tests/audio_test.odin knows what they sound like). Needs Linux with libsndfile1:
#   python3 tools/gen_test_sounds.py tests/fixtures
# beep.ogg  half a second in stereo: a tone on the left, nothing on the right.
# song.ogg  ten seconds, each one louder than the one before: second n is a tone of (n + 1) / 12.
import ctypes, ctypes.util, math, sys

sf = ctypes.CDLL(ctypes.util.find_library("sndfile") or "libsndfile.so.1")

class Info(ctypes.Structure):
    _fields_ = [("frames", ctypes.c_int64), ("samplerate", ctypes.c_int), ("channels", ctypes.c_int),
                ("format", ctypes.c_int), ("sections", ctypes.c_int), ("seekable", ctypes.c_int)]

sf.sf_open.restype = ctypes.c_void_p
sf.sf_open.argtypes = [ctypes.c_char_p, ctypes.c_int, ctypes.POINTER(Info)]
sf.sf_command.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p, ctypes.c_int]
sf.sf_writef_float.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float), ctypes.c_int64]
sf.sf_writef_float.restype = ctypes.c_int64
sf.sf_close.argtypes = [ctypes.c_void_p]

def write(path, rate, channels, frames):
    info = Info(samplerate=rate, channels=channels, format=0x200000 | 0x0060)  # Ogg, Vorbis
    f = sf.sf_open(path.encode(), 0x20, ctypes.byref(info))
    assert f, path
    quality = ctypes.c_double(0.1)
    sf.sf_command(f, 0x1300, ctypes.byref(quality), 8)  # SFC_SET_VBR_ENCODING_QUALITY
    for at in range(0, len(frames), 4096 * channels):
        part = frames[at:at + 4096 * channels]
        sf.sf_writef_float(f, (ctypes.c_float * len(part))(*part), len(part) // channels)
    sf.sf_close(f)

out = sys.argv[1]
tone = lambda i, rate: math.sin(i / rate * 440 * math.tau)
write(out + "/beep.ogg", 44100, 2, [x for i in range(22050) for x in (0.5 * tone(i, 44100), 0.0)])
write(out + "/song.ogg", 22050, 1, [(i // 22050 + 1) / 12 * tone(i, 22050) for i in range(220500)])
