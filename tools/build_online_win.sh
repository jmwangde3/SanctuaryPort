#!/usr/bin/env bash
# Windows/MSYS2 CLANG64 counterpart of tools/build_online.sh: builds out/online/sanctuarynet.dll.
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
# shellcheck source=msys2-env.sh
source ./msys2-env.sh
root=gpu/online
obj=out/online/obj
mkdir -p "$obj" out/online
CXX=${CXX:-clang++}
CC=${CC:-clang}
FLAGS=(-std=c++23 -O2 -DBOOST_ASIO_STANDALONE -DNDEBUG
       -DCPPHTTPLIB_OPENSSL_SUPPORT -DCPPHTTPLIB_ZLIB_SUPPORT -DBBNET_PORT_VERSION='"0.7"'
       -Wno-deprecated-declarations -Wno-missing-field-initializers)
CFLAGS=(-O2 -DNDEBUG)
INC=(-I "$root/bbnet20/include" -I "$root/bbnet20/compat" -I "$root/bbnet20"
     -I "$root/bbnet20/vendor/shadps4" -I "$root/bbnet20/vendor/shadps4/shadnet"
     -I out/online -I "$root" -I "$root/third_party" -I "$root/third_party/httplib"
     -I gpu/third_party/magic_enum/include -I gpu/online/third_party/wepoll)
proto=out/online/shadnet.pb.cc
if [[ ! -f $proto || $root/bbnet20/vendor/shadps4/shadnet/shadnet.proto -nt $proto ]]; then
    protoc --proto_path="$root/bbnet20/vendor/shadps4/shadnet" --cpp_out=out/online \
        "$root/bbnet20/vendor/shadps4/shadnet/shadnet.proto"
fi
sources=()
while IFS= read -r f; do sources+=("$f"); done < <(
    find "$root/bbnet20/vendor/shadps4/core/libraries/net" \
         "$root/bbnet20/vendor/shadps4/core/libraries/network" \
         "$root/bbnet20/vendor/shadps4/core/libraries/np" \
         "$root/bbnet20/vendor/shadps4/core/net" \
         "$root/bbnet20/vendor/shadps4/shadnet" -name '*.cpp' |
    grep -vE 'np_trophy\.cpp|trophy_ui\.cpp|np_sns_facebook_dialog\.cpp|np_profile_dialog(_ui)?\.cpp|np_commerce(_ui)?\.cpp')
sources+=("$root/bbnet20/bbnet_glue.cpp" "$root/bbnet20/d3/auth_hooks.cpp"
          "$root/bbnet20/d3/invitations.cpp" "$root/bbnet20/bbsc_stubs.cpp"
          "$root/stubs.cpp" "$root/bbnet20/compat/common/string_util.cpp" "$root/common/posix_win32.cpp")
while IFS= read -r f; do sources+=("$f"); done < <(find "$root/common" -maxdepth 2 -name '*.cpp')
while IFS= read -r f; do sources+=("$f"); done < <(find gpu/online/third_party/wepoll -maxdepth 1 -name "*.c")
sources+=("$proto")
echo "Compiling ${#sources[@]} sources"
for f in "${sources[@]}"; do
    o="$obj/$(printf '%s' "$f" | tr '/' '_').o"
    if [[ ! -f $o || $f -nt $o ]]; then
        comp="$CXX"; fl=("${FLAGS[@]}"); [[ $f == *.c ]] && { comp="$CC"; fl=("${CFLAGS[@]}"); }
        echo "CC $f"
        "$comp" "${fl[@]}" "${INC[@]}" -c "$f" -o "$o" || exit 1
    fi
done
objects=(); for f in "${sources[@]}"; do objects+=("$obj/$(printf '%s' "$f" | tr '/' '_').o"); done
"$CXX" -shared -o out/online/sanctuarynet.dll "${objects[@]}" \
    -Wl,--out-implib,out/online/libsanctuarynet.dll.a \
    out/gpu/sanctuary-probe.dll.a \
    $(pkg-config --libs --static protobuf | sed "s#-lprotobuf#/clang64/lib/libprotobuf.a#") \
    $(pkg-config --libs openssl zlib fmt sdl3) -lzydis -lcrypt32 -liphlpapi -lws2_32 -lpsapi -lwsock32 -lwinpthread
echo "Built $PWD/out/online/sanctuarynet.dll"
