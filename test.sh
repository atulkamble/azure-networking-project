#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
# Keep simulated commands inside this process, even when Azure CLI is installed.
export RG=myrg REGION=centralindia ZONE=example.com
unset ZONES WATCHER VM_COUNT EXISTS TAG HTTP_FLOW RECORD PAGE
az() {
  case "$*" in
    'network dns zone list '*) echo "${ZONES-example.com}" ;;
    'group exists '*) echo "${EXISTS:-false}" ;;
    'group show '*'--query location '*) echo centralindia ;;
    'network vnet subnet show '*) return 0 ;;
    'vm list '*) echo "${VM_COUNT:-0}" ;;
    'network watcher list '*) echo "${WATCHER:-}" ;;
    'network watcher configure --resource-group myrg --locations centralindia --enabled true -o none')
      [[ -z ${WATCHER:-} ]] || return 1 ;;
    'group show '*) echo "${TAG:-azure-networking-lab-v1}" ;;
    'network public-ip show '*) echo 192.0.2.1 ;;
    'network dns record-set a show '*) echo "${RECORD:-192.0.2.1}" ;;
    'resource list '*) echo 'Simulated lab resources' ;;
    'group delete -n myrg --yes') echo 'Simulated deletion' ;;
    *test-ip-flow*10.0.2.4:80*) echo "${HTTP_FLOW:-Allow}" ;;
    *test-ip-flow*10.0.2.4:22*) echo Deny ;;
    *show-backend-health*) echo 2 ;;
    *' create '*|*' add-record '*|*' set-record '*|'account show '*) return 0 ;;
    *) echo "Unexpected CLI command $*" >&2; return 1 ;;
  esac
}
curl() { echo "${PAGE:-Welcome to vm2}"; }
# Source in a subshell so the mock functions are always in scope.
run_lab() ( source ./lab.sh "$@" )

if [[ ${1:-} == demo ]]; then
  echo "Offline simulation. No Azure resources or live URLs are created."
  run_lab deploy
  echo "The sample URL is fictional. In Azure, open the printed URL and run bash lab.sh cleanup when finished."
  exit 0
fi

expect_failure() {
  local expected=$1 output
  shift
  if output=$(run_lab "$@" 2>&1); then
    echo "Expected failure: $expected" >&2
    exit 1
  fi
  [[ $output == *"$expected"* ]] || { echo "$output" >&2; exit 1; }
}

run_lab deploy >/dev/null
run_lab resume >/dev/null
WATCHER=regional run_lab resume >/dev/null
VM_COUNT=1 expect_failure 'no VMs' resume
TAG=other expect_failure 'Missing lab tag' resume
EXISTS=true expect_failure 'Cannot create myrg' deploy
HTTP_FLOW=Deny expect_failure 'Port 80 expected Allow' verify
RECORD=192.0.2.9 expect_failure 'DNS record differs' verify
PAGE=wrong expect_failure 'Unexpected response' verify
TAG=other expect_failure 'Missing lab tag' cleanup <<< myrg
ZONES='' expect_failure 'Missing DNS zone' verify
expect_failure 'Cancelled' cleanup <<< wrong
expect_failure 'Nothing deleted' cleanup <<< 'az group wait --name myrg --deleted'
expect_failure 'Cancelled' cleanup </dev/null
EXISTS=true expect_failure 'Deletion not confirmed' cleanup <<< myrg
[[ $(run_lab cleanup <<< myrg) == *'Simulated deletion'*'Deleted myrg.'* ]]

# No calls to AWS, public DNS or Azure during these tests.
aws() {
  case "$1 $2" in
    'sts get-caller-identity') echo test ;;
    'route53 list-hosted-zones-by-name') echo '{"HostedZones":[{"Name":"example.org.","Config":{"PrivateZone":false},"Id":"/hostedzone/Z1"}]}' ;;
    'route53 get-hosted-zone') echo '{"DelegationSet":{"NameServers":["ns.example.org"]}}' ;;
    'route53 change-resource-record-sets')
      jq -e --arg op "$expected_op" '
        (.Changes|length)==3 and all(.Changes[]; .Action==$op and .ResourceRecordSet.TTL==300)
        and [.Changes[].ResourceRecordSet.Name]==["azure.example.org.","app.example.org.","_azure-lab.azure.example.org."]
        and [.Changes[].ResourceRecordSet.ResourceRecords[0].Value]==["192.0.2.1","azure.example.org.","\"azure-networking-lab-v1 192.0.2.1\""]
      ' <<< "$6" >/dev/null || return 1
      echo /change/C1 ;;
    'route53 wait') [[ $5 == /change/C1 ]] ;;
    *) return 1 ;;
  esac
}
dig() {
  if [[ $2 == NS ]]; then echo "${server:-ns.example.org}."
  else echo "${address:-192.0.2.1}"; fi
}
dns_lab() ( DOMAIN=example.org; source ./route53.sh "$@" )
if command -v jq >/dev/null; then
  expected_op=CREATE dns_lab publish <<< 'CREATE example.org' >/dev/null
  expected_op=DELETE dns_lab remove <<< 'DELETE example.org' >/dev/null
  if server=wrong dns_lab publish <<< 'CREATE example.org' &>/dev/null; then exit 1; fi
  if expected_op=DELETE dns_lab remove <<< wrong &>/dev/null; then exit 1; fi
else
  echo "Install jq to include Route 53 change tests."
fi
dns_lab verify >/dev/null
if address=192.0.2.9 dns_lab verify &>/dev/null; then exit 1; fi
echo 'Offline checks passed.'
