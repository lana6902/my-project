#!/usr/bin/env bash
# Builds OpenSTA and downloads the ASAP7 libraries. For Ubuntu 24.04 (including WSL).
set -euo pipefail
cd "$(dirname "$0")"
SUDO=""; [ "$(id -u)" -eq 0 ] || SUDO=sudo
$SUDO apt-get update -qq
$SUDO apt-get install -y -qq git curl cmake g++ make tcl-dev swig bison flex automake autotools-dev libeigen3-dev libfmt-dev zlib1g-dev
mkdir -p tools lib
if [ ! -x tools/OpenSTA/build/sta ]; then
  curl -sSLf -o tools/cudd.tgz https://github.com/davidkebo/cudd/releases/download/v3.0.0/cudd-3.0.0.tar.gz
  mkdir -p tools/cudd-src && tar xf tools/cudd.tgz -C tools/cudd-src --strip-components=1
  (cd tools/cudd-src && ./configure --prefix="$PWD/../cudd" >/dev/null && make -j2 >/dev/null && make install >/dev/null)
  [ -d tools/OpenSTA ] || git clone -q --depth 1 https://github.com/parallaxsw/OpenSTA.git tools/OpenSTA
  cmake -S tools/OpenSTA -B tools/OpenSTA/build -DCUDD_DIR="$PWD/tools/cudd" -DCMAKE_BUILD_TYPE=Release
  cmake --build tools/OpenSTA/build -j2
fi
if [ ! -d tools/orfs ]; then
  git clone -q --depth 1 --filter=blob:none --no-checkout https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts.git tools/orfs
  git -C tools/orfs sparse-checkout set --no-cone '/flow/platforms/asap7/lib/NLDM/*_TT_*'
  git -C tools/orfs checkout -q
fi
N=tools/orfs/flow/platforms/asap7/lib/NLDM
for v in RVT LVT SLVT; do
  for f in SIMPLE AO OA; do gunzip -c $N/asap7sc7p5t_${f}_${v}_TT_nldm_211120.lib.gz > lib/${f}_${v}_TT.lib; done
  gunzip -c $N/asap7sc7p5t_INVBUF_${v}_TT_nldm_220122.lib.gz > lib/INVBUF_${v}_TT.lib
  cp $N/asap7sc7p5t_SEQ_${v}_TT_nldm_220123.lib lib/
  mv lib/asap7sc7p5t_SEQ_${v}_TT_nldm_220123.lib lib/SEQ_${v}_TT.lib
done
echo "DONE. Now run: tools/OpenSTA/build/sta -no_splash -exit first_check.tcl"
