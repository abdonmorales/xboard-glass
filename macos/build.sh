#!/bin/sh
# Builds "XBoard Glass.app" into macos/build from XBoard's own C sources plus
# the Cocoa front end in macos/cocoa.
#
# Needs the Xcode command line tools and, from Homebrew:
#   brew install cairo librsvg pango pkg-config
# No autoconf step is needed.
set -e
cd "$(dirname "$0")"

pkgs="cairo librsvg-2.0 pangocairo glib-2.0 gobject-2.0"
command -v pkg-config >/dev/null || { echo "pkg-config is missing (brew install pkg-config)"; exit 1; }
pkg-config --exists $pkgs || { echo "Missing libraries: brew install cairo librsvg pango"; exit 1; }

build=build${SANITIZE:+-asan}
obj=$build/obj
app="$build/XBoard Glass.app"
mkdir -p "$obj"

shared="backend board book childio common dialogs draw engineoutput evalgraph
        gamelist history lists menus moves nengineoutput nevalgraph ngamelist
        nhistory parser pgntags uci usounds usystem"

share=/usr/local/share
flags="-g -O2 -mmacosx-version-min=26.0 ${SANITIZE:+-fsanitize=address -fno-omit-frame-pointer} -DHAVE_CONFIG_H -Icocoa -I.. -Icocoa/shim
  -DXBOARD_DATADIR=$share/games/xboard -DXBOARD_INFODIR=$share/info
  -DXBOARD_LOCALEDIR=$share/locale -DXBOARD_MANDIR=$share/man
  -DXBOARD_SVGDIR=$share/games/xboard/svg -DXBOARD_SYSCONFDIR=/usr/local/etc
 "
cflags=$(pkg-config --cflags $pkgs)


# Rebuild an object when its source or any header is newer.
newest=$(ls -t ../*.h cocoa/*.h cocoa/shim/gtk/*.h build.sh | head -1)
compile() { # source object extra-flags...
  src=$1; out=$2; shift 2
  if [ ! -f "$out" ] || [ "$src" -nt "$out" ] || [ "$newest" -nt "$out" ]; then
    echo "  CC $src"
    xcrun clang $flags $cflags "$@" -c "$src" -o "$out"
  fi
}

for f in $shared; do compile ../$f.c $obj/$f.o -std=gnu17 -w; done
for f in cocoa/*.c; do compile $f $obj/x_$(basename $f .c).o -std=gnu17 -Wall -Wno-unused; done
for f in cocoa/*.m; do compile $f $obj/x_$(basename $f .m).o -fobjc-arc -std=gnu17 -Wall -Wno-unused; done

xcrun clang -mmacosx-version-min=26.0 ${SANITIZE:+-fsanitize=address} -o "$build/XBoardGlass" "$obj"/*.o $(pkg-config --libs $pkgs) \
  -framework Cocoa -framework QuartzCore -framework UniformTypeIdentifiers -lm

rm -rf "$app"
res="$app/Contents/Resources"
data="$res/share/xboard"
mkdir -p "$app/Contents/MacOS" "$data/svg" "$data/themes" "$data/sounds" "$res/etc" "$res/share/man/man6"
cp "$build/XBoardGlass" "$app/Contents/MacOS/"
cp ../osxapp/icons/XBoard.icns "$res/"
cp ../COPYING "$res/"
cp Info.plist "$app/Contents/"
cp ../svg/*.svg "$data/svg/"
cp -R ../themes/Mono ../themes/shogi ../themes/xiangqi "$data/themes/"
[ -d ../themes/chu ] && cp -R ../themes/chu "$data/themes/"
mkdir -p "$data/themes/textures"
cp ../png/wood*.png ../png/hatch.png ../png/xq*.png "$data/themes/textures/"
cp ../sounds/*.wav "$data/sounds/"
cp resources/xboard.conf "$res/etc/"
cp resources/xboard-glass.6 "$res/share/man/man6/"
cp -R "resources/XBoardGlass.help" "$res/"
hiutil -I lsm -Caf "$res/XBoardGlass.help/Contents/Resources/en.lproj/search.helpindex" \
  "$res/XBoardGlass.help/Contents/Resources/en.lproj" >/dev/null
codesign --force --sign - "$app"
echo "Built $PWD/$app"
