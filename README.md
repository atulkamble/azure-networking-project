# Azure Networking Project

Hands-on beginner lab: **Azure DNS → Network Watcher → Application Gateway**.

> **Run in order** from Azure Cloud Shell (Bash). This creates billable Azure resources; delete the lab resource group when finished. Commands are examples, not executed against your Azure subscription.

## 1. Concepts

| Service | Definition | Common use |
|---|---|---|
| Azure DNS | Hosts public DNS zones and records | Point a domain to a public IP |
| Network Watcher | Network monitoring and troubleshooting | Check NSG allow/deny decisions and connectivity |
| Application Gateway | Regional Layer 7 HTTP(S) load balancer | Route web requests to healthy backend servers |

**Request flow:**

```text
Browser
  |  DNS: www.example.com -> gateway public IP
  v
Application Gateway (HTTP listener, port 80)
  |  Request routing rule + backend health checks
  +------------------------+
  |                        |
  v                        v
vm1: Nginx               vm2: Nginx
10.0.2.x                 10.0.2.x
  +------------------------+
           |
     Web subnet / NSG

Network Watcher: inspect traffic allow/deny and effective NSG rules
```

## 2. Lab plan

| Item | Value |
|---|---|
| Resource group | `myrg` |
| Region | `centralindia` |
| VNet | `myvnet`, `10.0.0.0/16` |
| Gateway subnet | `gatewaysubnet`, `10.0.1.0/24` |
| Web subnet | `websubnet`, `10.0.2.0/24` |
| Backend VMs | `vm1`, `vm2` |
| Network security group | `webnsg` |
| NAT Gateway | `mynat` |
| Application Gateway | `mygateway`, Standard_v2 |
| Public DNS zone | `example.com` (**demo only**) |

**Prerequisites:** Azure subscription with sufficient quota, Azure CLI / Cloud Shell (Bash), permissions to create networking and VM resources, and SSH public key support. `example.com` is a reserved example domain: a zone created here will **not** change public DNS unless you own and delegate a different real domain. Keep the resource group exclusive to this lab. If `myrg` already contains other resources, choose a new resource group name and use it consistently.

## 3. Create resource group and network

**Why?** The VNet connects the backends. Application Gateway must live in its own dedicated subnet.

```bash
az login                          # Skip in Cloud Shell if already signed in
az account show -o table
az group create -n myrg -l centralindia

az network vnet create -g myrg -n myvnet \
  --address-prefixes 10.0.0.0/16 \
  --subnet-name websubnet --subnet-prefixes 10.0.2.0/24

az network vnet subnet create -g myrg --vnet-name myvnet \
  -n gatewaysubnet --address-prefixes 10.0.1.0/24

az network vnet subnet list -g myrg --vnet-name myvnet -o table
```

## 4. Practice A — Azure DNS

**Definition:** An Azure DNS zone stores public DNS records. An A record maps a name to IPv4; CNAME is an alias to another DNS name. Name servers (NS) identify the authoritative DNS service.

```text
www.example.com -> A record -> 20.10.10.10 (placeholder)
app.example.com -> CNAME -> www.example.com
```

**Portal:** Azure Portal → DNS zones → Create → open zone → Recordsets → Add.

Run:

```bash
# Step 1: Create demo DNS zone
az network dns zone create -g myrg -n example.com

# Step 2: Create an A record with a placeholder IP
az network dns record-set a add-record -g myrg -z example.com \
  -n www -a 20.10.10.10

# Step 3: Create an alias
az network dns record-set cname set-record -g myrg -z example.com \
  -n app -c www.example.com

# Step 4: Inspect records and authoritative name servers
az network dns record-set list -g myrg -z example.com -o table
az network dns zone show -g myrg -n example.com \
  --query nameServers -o table

# Step 5: Query Azure's authoritative DNS server directly
NS=$(az network dns zone show -g myrg -n example.com \
  --query 'nameServers[0]' -o tsv)
nslookup www.example.com "$NS"
dig @"$NS" www.example.com A +short
dig @"$NS" app.example.com CNAME +short
```

**Expected:** `www.example.com` returns the placeholder IP; `app.example.com` returns the CNAME. Normal internet DNS queries for this demo domain are not expected to use your new zone without domain delegation.

| Record | Remember |
|---|---|
| A / AAAA | IPv4 / IPv6 address |
| CNAME | Alias name |
| MX | Mail exchange |
| TXT | Text verification / SPF |
| NS / SOA | DNS authority |
| TTL | Resolver cache lifetime |

## 5. Practice B — Network Watcher + VMs

**Goal:** Demonstrate a permitted HTTP packet and a denied SSH packet using the NSG policy. Network Watcher IP flow verify checks NSG decisions, **not** whether the application is actually listening.

```text
Gateway subnet (10.0.1.0/24) --TCP 80--> webnsg --> vm1 / vm2  [ALLOW]
External source               --TCP 22--> webnsg --> vm1        [DENY]
```

### Step 1 — Network security group

```bash
az network nsg create -g myrg -n webnsg

# Permit backend HTTP only from the gateway subnet
az network nsg rule create -g myrg --nsg-name webnsg \
  -n AllowGatewayHTTP --priority 100 --direction Inbound \
  --access Allow --protocol Tcp \
  --source-address-prefixes 10.0.1.0/24 \
  --source-port-ranges '*' \
  --destination-address-prefixes '*' \
  --destination-port-ranges 80

az network nsg rule list -g myrg --nsg-name webnsg -o table
```

### Step 2 — Create private backend VMs

Do not assign public IP addresses. For a simple lab, use Azure Run Command instead of opening SSH to the internet. The same web NSG may be applied at subnet level to both VMs (avoids creating separate NSGs per VM):

```bash
az network vnet subnet update -g myrg --vnet-name myvnet \
  -n websubnet --network-security-group webnsg

for VM in vm1 vm2; do
  az vm create -g myrg -n "$VM" \
    --image Ubuntu2204 --size Standard_B2s \
    --vnet-name myvnet --subnet websubnet \
    --public-ip-address "" \
    --admin-username azureuser --generate-ssh-keys
done

az vm list-ip-addresses -g myrg -o table

IP1=$(az vm list-ip-addresses -g myrg -n vm1 \
  --query '[0].virtualMachine.network.privateIpAddresses[0]' -o tsv)
IP2=$(az vm list-ip-addresses -g myrg -n vm2 \
  --query '[0].virtualMachine.network.privateIpAddresses[0]' -o tsv)

echo "vm1=$IP1 vm2=$IP2"
```

### Step 3 — Enable/check Network Watcher

**Portal:** Network Watcher → Network diagnostic tools → IP flow verify.

```bash
az network watcher list -o table
# If Network Watcher is not enabled in this region:
az network watcher configure --locations centralindia --enabled true
```

### Step 4 — Test allow / deny

```bash
# Should allow: incoming HTTP from gateway subnet
az network watcher test-ip-flow -g myrg --vm vm1 \
  --direction Inbound --protocol TCP \
  --local "$IP1:80" --remote "10.0.1.10:50000" -o table

# Should deny: incoming SSH from public IP
az network watcher test-ip-flow -g myrg --vm vm1 \
  --direction Inbound --protocol TCP \
  --local "$IP1:22" --remote "8.8.8.8:50000" -o table
```

**Expected:** HTTP Allow (rule `AllowGatewayHTTP`), SSH Deny (default inbound deny). The remote IP here is only a test packet source; it does not connect to the VM.

### Step 5 — Examine effective rules

```bash
NIC=$(az vm show -g myrg -n vm1 \
  --query 'networkProfile.networkInterfaces[0].id' -o tsv)
az network nic list-effective-nsg --ids "$NIC" -o json
```

| Watcher feature | Purpose |
|---|---|
| IP flow verify | NSG rule allow/deny |
| Effective NSG | Combined security rules on the NIC |
| Next hop | Route selected for a packet |
| Connection troubleshoot | Actual connectivity testing |
| Topology | Network layout |

## 6. Practice C — Application Gateway

**Goal:** Send requests through one public IP to two private Nginx servers. A healthy backend answers; an unhealthy backend is removed from active routing.

```text
Public client
    |
    v
gatewayip (static public IP)
    |
    v
mygateway (Standard_v2 / port 80 / gatewaysubnet)
    |
    +--- health probe ---> vm1 private IP : 80
    |
    +--- health probe ---> vm2 private IP : 80
```

### Step 1 — Provide outbound internet to private VMs

**Why?** The VMs have no public IPs; Nginx installation needs internet access. NAT Gateway provides outbound connectivity without accepting unsolicited inbound connections.

```bash
az network public-ip create -g myrg -n natip \
  --sku Standard --allocation-method Static

az network nat gateway create -g myrg -n mynat \
  --public-ip-addresses natip --idle-timeout 10

az network vnet subnet update -g myrg --vnet-name myvnet \
  -n websubnet --nat-gateway mynat
```

### Step 2 — Install web servers

```bash
for VM in vm1 vm2; do
  az vm run-command invoke -g myrg -n "$VM" \
    --command-id RunShellScript \
    --scripts "apt-get update && apt-get install -y nginx && \
echo '<h1>Welcome to $VM</h1>' > /var/www/html/index.html && \
systemctl enable --now nginx && curl -fsS http://localhost/"
done
```

**Expected:** Each VM prints its own `Welcome to vm1` / `Welcome to vm2` page.

### Step 3 — Create gateway public IP

```bash
az network public-ip create -g myrg -n gatewayip \
  --sku Standard --allocation-method Static
```

### Step 4 — Create Application Gateway

```bash
az network application-gateway create -g myrg -n mygateway \
  --location centralindia --sku Standard_v2 --capacity 2 \
  --vnet-name myvnet --subnet gatewaysubnet \
  --public-ip-address gatewayip \
  --servers "$IP1" "$IP2" \
  --frontend-port 80 \
  --http-settings-port 80 \
  --http-settings-protocol Http \
  --priority 100
```

**Portal alternative:** Application Gateways → Create → Standard_v2 → dedicated gateway subnet → public frontend → HTTP listener port 80 → backend pool with vm1/vm2 private IPs → backend settings HTTP/80 → basic routing rule.

**Components:**

| Item | Purpose |
|---|---|
| Frontend IP | Entry point |
| Listener | Accepts HTTP traffic on port 80 |
| Rule | Maps listener to backend pool/settings |
| Backend pool | VM private addresses |
| Backend settings | Backend port and protocol |
| Health probe | Marks backend healthy/unhealthy |
| WAF SKU | Optional web application firewall; not enabled in this lab |

### Step 5 — Verify backend health

```bash
az network application-gateway show-backend-health \
  -g myrg -n mygateway -o json
```

**Expected:** Both backend servers show `Healthy`. If not, check Nginx, NSG port 80, backend IPs, and application gateway provisioning.

### Step 6 — Test HTTP load balancing

```bash
GWIP=$(az network public-ip show -g myrg -n gatewayip \
  --query ipAddress -o tsv)
echo "Open http://$GWIP"

for i in {1..10}; do curl -fsS "http://$GWIP"; echo; done
```

**Expected:** Responses can show both vm1 and vm2, though a small request sample is not guaranteed to alternate exactly.

### Step 7 — Test failure and recovery

```bash
# Simulate vm1 application failure
az vm run-command invoke -g myrg -n vm1 \
  --command-id RunShellScript --scripts "systemctl stop nginx"

# Recheck health after the probe has had time to run
az network application-gateway show-backend-health \
  -g myrg -n mygateway -o json

curl -fsS "http://$GWIP"    # Expect vm2 when vm1 is unhealthy

# Restore vm1
az vm run-command invoke -g myrg -n vm1 \
  --command-id RunShellScript --scripts "systemctl start nginx"

az network application-gateway show-backend-health \
  -g myrg -n mygateway -o json
```

### Step 8 — Join DNS and Application Gateway

Replace the placeholder DNS A record with the gateway's actual public IP.

```bash
az network dns record-set a remove-record -g myrg -z example.com \
  -n www -a 20.10.10.10

az network dns record-set a add-record -g myrg -z example.com \
  -n www -a "$GWIP"

dig @"$NS" www.example.com A +short

# Send a request with the demo hostname directly to the gateway;
# works without delegating example.com in the public DNS system.
curl --resolve "www.example.com:80:$GWIP" http://www.example.com
```

For normal public use, use a domain you own, create a zone for that domain, and delegate it to Azure's name servers at your registrar.

## 7. Troubleshooting

| Symptom | Check |
|---|---|
| DNS record not resolved | Zone/record, correct authoritative NS; delegation for real public domain |
| Application Gateway 502 | Backend health, Nginx running, port 80, NSG |
| Backend marked unhealthy | Web server response, health probe details |
| Nginx package installation fails | NAT Gateway, subnet association, outbound network access |
| HTTP timeout | Gateway listener, provisioning state, routing and network rules |
| IP flow shows Deny | Effective NSG rules, rule priority, source/destination/port |

## 8. Verification commands (quick reference)

```bash
az group show -n myrg -o table
az network vnet subnet list -g myrg --vnet-name myvnet -o table
az network dns record-set list -g myrg -z example.com -o table
az vm list-ip-addresses -g myrg -o table
az network nsg rule list -g myrg --nsg-name webnsg -o table
az network application-gateway show-backend-health -g myrg -n mygateway -o json
az resource list -g myrg -o table
```

## 9. Cleanup — last step

**Warning:** Delete `myrg` **only if it contains solely the lab resources**. Deletion is irreversible. Do not delete `NetworkWatcherRG`, which may be shared with other work.

```bash
az resource list -g myrg -o table   # Review before deleting!
az group delete -n myrg --yes --no-wait

# Later, verify removal:
az group exists -n myrg            # false means deleted
```

## 10. Points to remember

1. **DNS translates names to addresses; it does not route HTTP requests.**
2. **Network Watcher diagnoses network rules and connectivity; it is not a load balancer.**
3. **Application Gateway works at Layer 7 and uses listener → rule → backend.**
4. **Application Gateway needs a dedicated subnet and reachable, healthy backends.**
5. **NSGs filter traffic; allowing port 80 alone does not start Nginx.**
6. **Use Network Watcher IP flow verify for allow/deny and backend health for gateway troubleshooting.**
7. **Clean up paid resources after the lab.**

## Microsoft documentation

- [Azure DNS](https://learn.microsoft.com/en-us/azure/dns/)
- [Network Watcher IP flow verify](https://learn.microsoft.com/en-us/azure/network-watcher/diagnose-vm-network-traffic-filtering-problem-cli)
- [Application Gateway quickstart](https://learn.microsoft.com/en-us/azure/application-gateway/quick-create-cli)
- [Azure CLI application-gateway](https://learn.microsoft.com/en-us/cli/azure/network/application-gateway)
