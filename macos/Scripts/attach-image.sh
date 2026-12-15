# Source from the packaging scripts. Keep the image on the build volume, but
# let Disk Arbitration choose its mount point (nested mounts may be denied).
attach_image() {
    diskutil image attach --plist --nobrowse "$@" | /usr/bin/python3 -c '
import plistlib, sys
volumes = [entry["mount-point"] for entry in plistlib.loads(sys.stdin.buffer.read())["system-entities"] if "mount-point" in entry]
if len(volumes) != 1 or not volumes[0].startswith("/Volumes/"):
    sys.exit("Expected one mounted volume")
print(volumes[0])
'
}
