#!/usr/bin/env bash
set -euo pipefail
rg=${RG:-myrg}
region=${REGION:-centralindia}
zone=${ZONE:-example.com}
tag=azure-networking-lab-v1

die() { echo "$*" >&2; exit 1; }
create() { az "$@" -g "$rg" -o none; }
gateway_ip() {
  az network public-ip show -g "$rg" -n gatewayip --query ipAddress -o tsv
}
check_group() {
  local owner
  owner=$(az group show -n "$rg" --query tags.lab -o tsv)
  [[ $owner == "$tag" ]] || die "Missing lab tag on $rg"
}
deploy() {
  local config
  config="$(dirname "${BASH_SOURCE[0]}")/cloud-init.yaml"
  [[ -s $config ]] || die "Download cloud-init.yaml alongside lab.sh before deploying."
  local exists
  exists=$(az group exists -n "$rg" -o tsv)
  [[ $exists == false ]] || die "Cannot create $rg. The group already exists. Changing REGION does not move it. Choose an unused RG or run bash lab.sh cleanup for the old lab. Skip verify until deployment completes."
  echo "Deploying to $rg in $region. If deployment stops, check the group for billable resources."
  az group create -n "$rg" -l "$region" --tags lab="$tag" -o none
  echo "Creating network in $rg"
  for pip in natip gatewayip; do
    create network public-ip create -n "$pip" --sku Standard --allocation-method Static
  done
  create network nat gateway create -n mynat --public-ip-addresses natip
  create network nsg create -n webnsg
  create network nsg rule create --nsg-name webnsg -n GatewayHTTP --priority 100 \
    --direction Inbound --access Allow --protocol Tcp --source-address-prefixes 10.0.1.0/24 --destination-port-ranges 80
  create network nsg rule create --nsg-name webnsg -n DenyOtherInbound --priority 200 \
    --direction Inbound --access Deny --protocol '*' --source-address-prefixes '*' --destination-port-ranges '*'
  create network vnet create -n myvnet --address-prefixes 10.0.0.0/16 \
    --subnet-name appgwsubnet --subnet-prefixes 10.0.1.0/24
  create network vnet subnet create --vnet-name myvnet -n websubnet --address-prefixes 10.0.2.0/24 \
    --network-security-group webnsg --nat-gateway mynat
  finish_deployment
}

# Resume only at the checkpoint after network creation and before VM creation.
resume() {
  check_group
  [[ $(az group show -n "$rg" --query location -o tsv) == "$region" ]] || die "Check REGION for $rg"
  az network vnet subnet show -g "$rg" --vnet-name myvnet -n websubnet -o none
  [[ $(az vm list -g "$rg" --query 'length(@)' -o tsv) == 0 ]] || die "Resume requires a lab with no VMs."
  finish_deployment
}

finish_deployment() {
  local config
  config="$(dirname "${BASH_SOURCE[0]}")/cloud-init.yaml"
  [[ -s $config ]] || die "Missing cloud-init.yaml"
  echo "Checking Network Watcher in $region"
  local watcher
  watcher=$(az network watcher list --query "[?location=='$region'].name | [0]" -o tsv)
  if [[ -z $watcher ]]; then
    az network watcher configure --resource-group "$rg" --locations "$region" --enabled true -o none
  fi
  for i in 1 2; do
    echo "Creating vm$i"
    create vm create -n "vm$i" --image Ubuntu2204 --size "${VM_SIZE:-Standard_B1s}" \
      --admin-username azureuser --generate-ssh-keys --vnet-name myvnet --subnet websubnet \
      --private-ip-address "10.0.2.$((i+3))" --public-ip-address "" --nsg "" \
      --custom-data "$config"
  done
  echo "Creating Application Gateway"
  create network application-gateway create -n mygateway --sku Standard_v2 --capacity 2 \
    --vnet-name myvnet --subnet appgwsubnet --public-ip-address gatewayip \
    --servers 10.0.2.4 10.0.2.5 --frontend-port 80 --http-settings-port 80 \
    --http-settings-protocol Http --priority 100
  echo "Setting up DNS records in $zone"
  create network dns zone create -n "$zone"
  local ip
  ip=$(gateway_ip)
  create network dns record-set a add-record -z "$zone" -n www -a "$ip"
  create network dns record-set cname set-record -z "$zone" -n app -c "www.$zone."
  verify
}
flow() {
  local result
  result=$(az network watcher test-ip-flow -g "$rg" --vm vm1 --direction Inbound --protocol TCP \
    --local "10.0.2.4:$1" --remote "$2:50000" --query access -o tsv)
  [[ $result == "$3" ]] || die "Port $1 expected $3, got $result"
  echo "Port $1 from $2 returned $result"
}
verify() {
  check_group
  local ip record count body zones
  zones=$(az network dns zone list -g "$rg" --query '[].name' -o tsv)
  grep -Fxiq -- "$zone" <<< "$zones" || die "Missing DNS zone $zone in $rg. Check RG and ZONE. If deployment stopped early, resolve that error before running verify."
  ip=$(gateway_ip)
  record=$(az network dns record-set a show -g "$rg" -z "$zone" -n www --query 'aRecords[0].ipv4Address' -o tsv)
  [[ -n $ip && $record == "$ip" ]] || die "DNS record differs from gateway IP"
  echo "1. DNS record: www.$zone points to gateway $ip"
  echo "2. Network Watcher: expect gateway HTTP (80) to pass and internet SSH (22) to be blocked."
  flow 80 10.0.1.10 Allow
  flow 22 8.8.8.8 Deny
  echo "3. Application Gateway: checking both web servers."
  for attempt in {1..30}; do
    count=$(az network application-gateway show-backend-health -g "$rg" -n mygateway \
      --query "length(backendAddressPools[].backendHttpSettingsCollection[].servers[] | [?health=='Healthy'])" -o tsv)
    [[ $count == 2 ]] && break
    echo "$count of 2 healthy. Checking again in 10 seconds."
    sleep 10
  done
  [[ $count == 2 ]] || die "Only $count healthy backends. Check Nginx, then run bash lab.sh verify."
  echo "4. HTTP: requesting the page through the gateway."
  body=$(curl --noproxy '*' -fsS --max-time 20 --resolve "www.$zone:80:$ip" "http://www.$zone/")
  [[ $body =~ ^Welcome\ to\ vm[12]$ ]] || die "Unexpected response: $body"
  echo "Both backends healthy. http://$ip/ returned $body"
}

case ${1:-} in
  deploy|resume|verify|cleanup)
    command -v az >/dev/null || die "Open Azure Cloud Shell in Bash, or run bash test.sh demo offline."
    az account show --query '[name,id]' -o tsv ;;
  *) die "Usage: bash lab.sh deploy|resume|verify|cleanup" ;;
esac
case $1 in
  deploy) deploy ;;
  resume) resume ;;
  verify) verify ;;
  cleanup)
    check_group
    az resource list -g "$rg" -o table
    echo "If you published Route 53 records, remove them with bash route53.sh remove before releasing this IP."
    echo "WARNING: This deletes the entire group $rg and all resources listed above."
    echo "Enter only the group name below. Any other input cancels. Do not paste a shell command."
    IFS= read -r -p "Type $rg and press Enter: " answer || die "Cancelled. No deletion requested."
    [[ $answer == "$rg" ]] || die "Cancelled. Nothing deleted. Run bash lab.sh cleanup again and type only $rg at the prompt."
    echo "Deleting $rg. Wait for confirmation before deploying again."
    az group delete -n "$rg" --yes
    remaining=$(az group exists -n "$rg" -o tsv)
    [[ $remaining == false ]] || die "Deletion not confirmed. Check az group exists -n $rg before reusing the name."
    echo "Deleted $rg. You can now run bash lab.sh deploy." ;;
esac
