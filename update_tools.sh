#!/usr/bin/env bash
# Update the toolbox submodules (SARAH, SSP, SPheno, CalcHEP, micrOMEGAs,
# MadGraph) to a given upstream release, following the procedure documented in
# README.md: download the official tarball, replace the content of the
# submodule, and create the commit (and optionally the tag) 'vN.N.N'.
set -uo pipefail

TARBALLS=${TARBALLS:-tarballs}

# Submodule directory of each tool
declare -A TOOL_DIR=(
    [sarah]=SARAH
    [ssp]=SSP
    [spheno]=SPheno
    [calchep]=calchep
    [micromegas]=micromegas
    [madgraph]=madgraph
)
# Default versions: latest upstream releases known to work with this repository
declare -A TOOL_VERSION=(
    [sarah]=4.15.5
    [ssp]=1.2.5
    [spheno]=4.0.7
    [calchep]=3.9.2
    [micromegas]=7.1.4
    [madgraph]=3.7.2
)
TOOLS_ORDER="sarah ssp spheno calchep micromegas madgraph"

function usage {
    cat <<EOF
USAGE: $0 [options] [TOOL[=VERSION] ...]

Tools: $TOOLS_ORDER (default: all)

Options:
  -c, --check      only report the pinned, installed and latest versions
  -l, --latest     use the latest version published upstream
  -n, --dry-run    show what would be done without touching anything
      --no-commit  update the files but do not commit inside the submodule
  -t, --tag        also create the tag vN.N.N inside the submodule
  -p, --push       push the commit (and the tag) to the submodule remote
  -h, --help       this help

Examples:
  $0 --check
  $0 sarah=4.15.5 spheno=4.0.7
  $0 --latest --tag micromegas
EOF
}

function tarball_name {
    local tool=$1 version=$2
    case $tool in
        sarah)      echo "SARAH-$version.tar.gz";;
        ssp)        echo "SSP-$version.tar.gz";;
        spheno)     echo "SPheno-$version.tar.gz";;
        calchep)    echo "calchep_$version.tgz";;
        micromegas) echo "micromegas_$version.tgz";;
        madgraph)   echo "mg5amcnlo-$version.tar.gz";;
    esac
}

function tarball_url {
    local tool=$1 version=$2
    case $tool in
        sarah|ssp)  echo "https://sarah.hepforge.org/downloads/$(tarball_name "$tool" "$version")";;
        spheno)     echo "https://spheno.hepforge.org/downloads/$(tarball_name "$tool" "$version")";;
        calchep)    echo "https://theory.sinp.msu.ru/~pukhov/CALCHEP/$(tarball_name "$tool" "$version")";;
        micromegas) echo "https://micromegasdm.github.io/downloadarea/v${version%.*}/$(tarball_name "$tool" "$version")";;
        madgraph)   echo "https://github.com/mg5amcnlo/mg5amcnlo/archive/refs/tags/v$version.tar.gz";;
    esac
}

# Latest version published in the official download area of each tool
function latest_version {
    local tool=$1 html
    case $tool in
        sarah|ssp)
            html=$(curl -sL --max-time 60 https://sarah.hepforge.org/downloads/)
            if [ "$tool" == sarah ]; then
                echo "$html" | grep -oE 'SARAH-[0-9]+(\.[0-9]+)+\.tar\.gz' \
                    | sed -e 's/^SARAH-//' -e 's/\.tar\.gz$//' | sort -V | tail -n1
            else
                echo "$html" | grep -oE 'SSP-[0-9]+(\.[0-9]+)+\.tar\.gz' \
                    | sed -e 's/^SSP-//' -e 's/\.tar\.gz$//' | sort -V | tail -n1
            fi
            ;;
        spheno)
            curl -sL --max-time 60 https://spheno.hepforge.org/downloads/ \
                | grep -oE 'SPheno-[0-9]+(\.[0-9]+)+\.tar\.gz' \
                | sed -e 's/^SPheno-//' -e 's/\.tar\.gz$//' | sort -V | tail -n1
            ;;
        calchep)
            curl -sL --max-time 60 https://theory.sinp.msu.ru/~pukhov/calchep.html \
                | grep -oE 'calchep_[0-9]+(\.[0-9]+)+\.tgz' \
                | sed -e 's/^calchep_//' -e 's/\.tgz$//' | sort -V | tail -n1
            ;;
        micromegas)
            curl -sL --max-time 60 https://micromegasdm.github.io/navigationverticale.html \
                | grep -oE 'v[0-9]+\.[0-9]+/install_[0-9.]+\.html' \
                | grep -oE '^v[0-9]+\.[0-9]+' | sort -V | tail -n1 \
                | while read -r series; do
                      curl -sL --max-time 60 "https://micromegasdm.github.io/$series/install_${series#v}.html" \
                          | grep -oE 'micromegas_[0-9]+(\.[0-9]+)+\.tgz' \
                          | sed -e 's/^micromegas_//' -e 's/\.tgz$//' | sort -V | tail -n1
                  done
            ;;
        madgraph)
            git ls-remote --tags https://github.com/mg5amcnlo/mg5amcnlo.git 2>/dev/null \
                | grep -oE 'refs/tags/v[0-9]+(\.[0-9]+)+$' \
                | sed -e 's|.*/v||' | sort -V | tail -n1
            ;;
    esac
}

# Version currently checked out in the submodule, from its tags
function installed_version {
    local dir=$1
    [ -d "$dir/.git" ] || [ -f "$dir/.git" ] || { echo "not-initialized"; return; }
    local v
    v=$(git -C "$dir" describe --tags --abbrev=0 2>/dev/null)
    echo "${v:-unknown}"
}

function download {
    local url=$1 path=$2
    # Some servers answer a missing tarball with an HTML error page and a 200
    # code, so the downloaded file is always checked to be a valid tarball
    if [ -s "$path" ] && tar -tzf "$path" > /dev/null 2>&1; then
        echo "Using already downloaded $path"
        return 0
    fi
    rm -f "$path"
    mkdir -p "$(dirname "$path")"
    echo "Downloading $url"
    if command -v wget > /dev/null; then
        wget -q -O "$path" "$url"
    else
        curl -sSfL -o "$path" "$url"
    fi
    if [ $? -ne 0 ] || [ ! -s "$path" ] || ! tar -tzf "$path" > /dev/null 2>&1; then
        rm -f "$path"
        echo "ERROR! Download of $url failed: not a valid tarball" >&2
        return 1
    fi
}

function update_tool {
    local tool=$1 version=$2
    local dir=${TOOL_DIR[$tool]}
    local url path
    url=$(tarball_url "$tool" "$version")
    path=$TARBALLS/$(tarball_name "$tool" "$version")

    echo "==============================================================================="
    echo "$tool: $(installed_version "$dir") -> v$version"
    # Without the submodule git metadata the commit would go to this repository
    local initialized=True
    if [ ! -d "$dir" ] || [ "$(installed_version "$dir")" == not-initialized ]; then
        initialized=False
        echo "ERROR! $dir is not an initialized submodule." >&2
        echo "Run: git submodule update --init $dir" >&2
    fi

    if [ "$DRY_RUN" == True ]; then
        echo "would download $url"
        echo "would replace the content of $dir and commit 'v$version'"
        return 0
    fi
    [ "$initialized" == True ] || return 1

    download "$url" "$path" || return 1

    # Unpack first, so that a broken tarball does not destroy the submodule
    local tmp
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/${tool}.XXXXXX") || return 1
    if ! tar -zxf "$path" -C "$tmp" --strip-components=1; then
        rm -rf "$tmp"
        echo "ERROR! Extraction of $path failed" >&2
        return 1
    fi
    # Replace the content of the submodule, keeping its git metadata
    find "$dir" -mindepth 1 -maxdepth 1 -not -name '.git' -exec rm -rf {} +
    find "$tmp" -mindepth 1 -maxdepth 1 -exec mv {} "$dir" \; || return 1
    rm -rf "$tmp"
    # git does not track empty directories, expected by some of the tools
    find "$dir" -type d -empty -not -path "$dir/.git/*" -exec touch {}/.gitkeep \;

    if [ "$NO_COMMIT" == True ]; then
        echo "$dir updated to v$version (not committed)"
        return 0
    fi

    git -C "$dir" add -A || return 1
    if [ -z "$(git -C "$dir" status --porcelain)" ]; then
        echo "$dir already at v$version, nothing to commit"
        return 0
    fi
    git -C "$dir" commit -q -m "v$version" || return 1
    echo "Created commit 'v$version' inside $dir"

    if [ "$TAG" == True ]; then
        git -C "$dir" tag -a -m "$(tarball_name "$tool" "$version")" "v$version" || return 1
        echo "Created tag v$version inside $dir"
    fi
    if [ "$PUSH" == True ]; then
        git -C "$dir" push origin HEAD || return 1
        if [ "$TAG" == True ]; then
            git -C "$dir" push origin "v$version" || return 1
        fi
    fi
}

CHECK=False
LATEST=False
DRY_RUN=False
NO_COMMIT=False
TAG=False
PUSH=False
requested=""
while [ $# -gt 0 ]; do
    case $1 in
        -h|--help)      usage; exit 0;;
        -c|--check)     CHECK=True;;
        -l|--latest)    LATEST=True;;
        -n|--dry-run)   DRY_RUN=True;;
        --no-commit)    NO_COMMIT=True;;
        -t|--tag)       TAG=True;;
        -p|--push)      PUSH=True;;
        -*)             echo "ERROR! Unknown option: $1" >&2; usage; exit 1;;
        *)              requested="$requested $1";;
    esac
    shift
done

# Fill the requested tools and their versions
declare -A WANTED
for item in ${requested:-$TOOLS_ORDER}; do
    tool=$(echo "${item%%=*}" | tr '[:upper:]' '[:lower:]')
    version=""
    if [ "$item" != "${item#*=}" ]; then
        version=${item#*=}
    fi
    if [ -z "${TOOL_DIR[$tool]:-}" ]; then
        echo "ERROR! Unknown tool: $tool" >&2
        usage
        exit 1
    fi
    if [ "$version" ] && [ ! "$(echo "$version" | grep -E '^[0-9]+(\.[0-9]+)+$')" ]; then
        echo "ERROR! Wrong version format for $tool: $version" >&2
        exit 1
    fi
    WANTED[$tool]=$version
done

if [ "$CHECK" == True ]; then
    printf "%-12s %-16s %-10s %s\n" TOOL INSTALLED PINNED LATEST
    for tool in $TOOLS_ORDER; do
        [ -n "${WANTED[$tool]+x}" ] || continue
        latest=$(latest_version "$tool")
        printf "%-12s %-16s %-10s %s\n" "$tool" \
            "$(installed_version "${TOOL_DIR[$tool]}")" \
            "v${TOOL_VERSION[$tool]}" "${latest:+v}${latest:-lookup-failed}"
    done
    exit 0
fi

status=0
for tool in $TOOLS_ORDER; do
    [ -n "${WANTED[$tool]+x}" ] || continue
    version=${WANTED[$tool]}
    if [ -z "$version" ] && [ "$LATEST" == True ]; then
        version=$(latest_version "$tool")
        if [ -z "$version" ]; then
            echo "ERROR! Could not find the latest version of $tool upstream" >&2
            status=1
            continue
        fi
    fi
    if [ -z "$version" ]; then
        version=${TOOL_VERSION[$tool]}
    fi
    update_tool "$tool" "$version" || status=1
done

cat <<EOF
===============================================================================
Recompile the tools with ./install.sh and register the new submodule commits in
this repository with:
  git commit -am 'Updated Submodules tags'
EOF
exit $status
