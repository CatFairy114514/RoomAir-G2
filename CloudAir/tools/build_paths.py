# Appended to the board's PlatformIO pre-build script by overlay.py.
# Keep diagnostic file names portable, including in the rebuilt Arduino core.
from SCons.Script import Import
Import("env")
import re
for key, short in [("$PROJECT_DIR","board"), ("$PROJECT_PACKAGES_DIR","sdk"),
                   ("$PROJECT_CORE_DIR","pio")]:
    prefix = env.subst(key)
    if prefix and Path(prefix).is_absolute():
        env.Append(CCFLAGS=["-ffile-prefix-map=" + prefix + "=" + short])

def portable_diagnostics(source, target, env):
    # The vendor's precompiled newlib carries two CI paths as assertion text.
    # Restrict this change to the known NUL-terminated dtoa/mprec strings and
    # preserve section sizes. This runs before esptool constructs the image.
    file = Path(target[0].get_abspath())
    data = file.read_bytes()
    matcher = re.compile(rb"/Users/[^/\0]+/\.gitlab-runner/builds/[^/\0]+/0/idf/"
                         rb"crosstool-NG/\.build/xtensa-esp32-elf/src/newlib/"
                         rb"(newlib/libc/stdlib/(?:dtoa|mprec)\.c)\x00")
    clean = matcher.sub(lambda m: m[1].ljust(len(m[0]), b"\x00"), data)
    if clean != data:
        file.write_bytes(clean)

env.AddPostAction("$BUILD_DIR/${PROGNAME}.elf", portable_diagnostics)
