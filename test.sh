#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
az() {
  case "$*" in
    'group exists '*) echo "${EXISTS:-false}" ;;
    'group show '*) echo "${TAG:-azure-networking-lab-v1}" ;;
    'network public-ip show '*|'network dns record-set a show '*) echo 192.0.2.1 ;;
    *test-ip-flow*10.0.2.4:80*) echo "${HTTP_FLOW:-Allow}" ;;
    *test-ip-flow*10.0.2.4:22*) echo Deny ;;
    *show-backend-health*) echo 2 ;;
    *' create '*|*' configure '*|*' add-record '*|*' set-record '*|'account show '*) return 0 ;;
    *) echo "Unexpected CLI command $*" >&2; return 1 ;;
  esac
}
curl() { echo 'Welcome to vm2'; }
export -f az curl
bash lab.sh deploy
if EXISTS=true bash lab.sh deploy; then exit 1; fi
if HTTP_FLOW=Deny bash lab.sh verify; then exit 1; fi
if TAG=other bash lab.sh cleanup <<< myrg; then exit 1; fi
echo 'Mock checks passed'
