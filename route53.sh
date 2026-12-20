#!/usr/bin/env bash
set -euo pipefail
export AWS_PAGER=""
rg=${RG:-myrg}
readonly domain=atulkamble.in
host=azure.$domain
alias_name=app.$domain
fail() { echo "$*" >&2; exit 1; }

case ${1:-} in
  publish|verify|remove) ;;
  *) fail "Usage: bash route53.sh publish|verify|remove" ;;
esac
[[ ${DOMAIN:-$domain} == "$domain" ]] || fail "This project only manages atulkamble.in. Unset DOMAIN to continue."
[[ $(az group show -n "$rg" --query tags.lab -o tsv) == azure-networking-lab-v1 ]] || fail "Check the lab group."
ip=$(az network public-ip show -g "$rg" -n gatewayip --query ipAddress -o tsv)
[[ $ip =~ ^[0-9]+(\.[0-9]+){3}$ ]] || fail "Missing gateway IP."

check_page() {
  local page
  page=$(curl --noproxy '*' -fsS --max-time 20 "$@")
  [[ $page =~ ^Welcome\ to\ vm[12]$ ]] || fail "Unexpected Nginx page"
  echo "$page"
}

if [[ $1 == verify ]]; then
  for name in "$host" "$alias_name"; do
    answer=$(dig +short A "$name." @1.1.1.1)
    [[ ${answer##*$'\n'} == "$ip" ]] || fail "$name doesn't resolve to $ip yet. Check delegation and retry after caching expires."
    echo "http://$name/ resolves to $ip"
    check_page "http://$name/"
  done
  exit 0
fi

# Require a unique public zone in the signed-in AWS account.
zones=$(aws route53 list-hosted-zones-by-name --dns-name "$domain." --output json)
id=$(jq -er --arg d "$domain." '[.HostedZones[] | select(.Name==$d and .Config.PrivateZone==false)] | if length==1 then .[0].Id else error("Expected exactly one matching public hosted zone") end' <<< "$zones")
id=${id##*/}
action=DELETE
if [[ $1 == publish ]]; then
  action=CREATE
  check_page --resolve "$host:80:$ip" "http://$host/"
  assigned=$(aws route53 get-hosted-zone --id "$id" --output json | jq -er '.DelegationSet.NameServers[]' | sort)
  public=$(dig +short NS "$domain." @1.1.1.1 | sed 's/\.$//' | sort)
  [[ -n $public && $public == "$assigned" ]] || fail "Public nameservers differ from this Route 53 zone. Check domain delegation."
fi

# Atomic CREATE prevents overwrites. DELETE requires every record to match.
batch=$(jq -n --arg op "$action" --arg h "$host." --arg a "$alias_name." --arg ip "$ip" '
  def change($name; $type; $value):
    {Action:$op,ResourceRecordSet:{Name:$name,Type:$type,TTL:300,ResourceRecords:[{Value:$value}]}};
  {Changes:[change($h;"A";$ip),change($a;"CNAME";$h),
            change(("_azure-lab."+$h);"TXT";("\"azure-networking-lab-v1 "+$ip+"\""))]}')
aws sts get-caller-identity --query Account --output text
echo "$action in zone $id (TTL 300): $host A $ip, $alias_name CNAME $host, _azure-lab.$host TXT ownership marker"
IFS= read -r -p "Type $action $domain to confirm: " answer
[[ $answer == "$action $domain" ]] || fail "Cancelled."
change=$(aws route53 change-resource-record-sets --hosted-zone-id "$id" --change-batch "$batch" --query ChangeInfo.Id --output text)
echo "Submitted $change. Waiting for Route 53."
aws route53 wait resource-record-sets-changed --id "$change"
if [[ $1 == publish ]]; then
  echo "Published. Run bash route53.sh verify after DNS caches refresh."
else
  echo "Removed. Allow at least 300 seconds for caches to expire before releasing the gateway IP."
fi
