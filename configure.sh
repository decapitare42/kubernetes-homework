#!/usr/bin/env bash
# One-time helper: replace the placeholder Neptun code and ports everywhere in the repo.
#
#   ./configure.sh <NEPTUN> <RANDOM_PORT_1> <RANDOM_PORT_2>
#   ./configure.sh XYZ789 8123 30123
#
# Placeholders used in the repo:  abc123 / ABC123 (Neptun), 18080 (RandomPort-1), 31234 (RandomPort-2)
set -euo pipefail

if [[ $# -lt 3 || $# -gt 4 ]]; then
  echo "usage: $0 <NEPTUN> <RANDOM_PORT_1> <RANDOM_PORT_2> [IMAGE_REPO]" >&2
  echo "  IMAGE_REPO example: docker.io/myuser/python-homework (default: python-homework)" >&2
  exit 1
fi
NEPTUN_UPPER="$(echo "$1" | tr '[:lower:]' '[:upper:]')"
NEPTUN_LOWER="$(echo "$1" | tr '[:upper:]' '[:lower:]')"   # namespaces must be lowercase
PORT1="$2"; PORT2="$3"; IMAGE_REPO="${4:-}"

if (( PORT2 < 30000 || PORT2 > 32767 )); then
  echo "WARNING: NodePort $PORT2 is outside the default 30000-32767 range" >&2
fi

cd "$(dirname "${BASH_SOURCE[0]}")"
grep -rlE 'abc123|ABC123|18080|31234' --exclude=configure.sh --exclude-dir=.git . |
  while read -r f; do
    sed -i -e "s/abc123/${NEPTUN_LOWER}/g" -e "s/ABC123/${NEPTUN_UPPER}/g" \
           -e "s/18080/${PORT1}/g" -e "s/31234/${PORT2}/g" "$f"
    echo "updated $f"
  done

# Optional: image repository (only the image fields, not the documentation)
if [[ -n "$IMAGE_REPO" ]]; then
  sed -i -E "s#(image: )python-homework:#\1${IMAGE_REPO}:#" k8s/*.yaml
  sed -i -E "s#^(    repository: )python-homework( |$)#\1${IMAGE_REPO}\2#" helm/webapp/values.yaml
  echo "image repository set to ${IMAGE_REPO}"
fi
echo "Done: namespace=${NEPTUN_LOWER}, chart=${NEPTUN_UPPER}HW, backend port=${PORT1}, nodePort=${PORT2}"
