#!/usr/bin/env bash
# Refresh the toolbox infrastructure (configure, butler, Makefile, ...) from an
# official SARAH toolbox release. Use ./update_tools.sh to update the tools
# themselves (SARAH, SSP, SPheno, CalcHEP, micrOMEGAs, MadGraph).
set -uo pipefail
tv=${1:-2.0.3}
if [ ! "$(echo $tv | grep -E '^[0-9]+(\.[0-9]+)+$')" ];then
    echo "USAGE: $0 [N.N.N] # toolbox version, e.g: 2.0.3"
    exit 1
fi
tarball=toolbox-$tv.tar.gz
url=https://sarah.hepforge.org/downloads/$tarball

mkdir -p tarballs
cd tarballs || exit 1
if [ ! -s "$tarball" ];then
    wget -q "$url" || { echo "ERROR! Download of $url failed"; exit 1; }
fi
tar -zxf "$tarball"
rsync -avxz toolbox-$tv/ ../../
cd toolbox-$tv || exit 1
./configure --disable-whizard --disable-higgsbounds --disable-higgssignals
cd ../../ || exit 1
for i in SSP SARAH SPHENO calchep micromegas madgraph; do
    rsync -avxz tarballs/toolbox-$tv/$i/ $i
done
#rm -rf tarballs/toolbox-$tv*
patch README < README.patch
#Make user independent
patch Makefile < Makefile.patch
patch butler < butler.patch
echo "Check if new files were added with: git status"
