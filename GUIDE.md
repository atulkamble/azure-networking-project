# Azure networking reference

[Return to the practice steps](README.md#quick-start)

Run these commands from the project directory after deployment. If you reopen Cloud Shell, select the same subscription and restore the variables from step 3.

## How traffic flows

```mermaid
flowchart TD
    Client[Browser] -. DNS lookup when delegated .-> DNS[Azure DNS]
    DNS -. Gateway public IP .-> Client
    Client -->|HTTP 80| GW[Static public IP gatewayip]
    subgraph VNet["myvnet · 10.0.0.0/16"]
        subgraph Gateway["appgwsubnet · 10.0.1.0/24"]
            AG[mygateway · Standard_v2]
        end
        subgraph Web["websubnet · 10.0.2.0/24"]
            NSG[webnsg]
            NSG --> VM1[vm1 · 10.0.2.4]
            NSG --> VM2[vm2 · 10.0.2.5]
        end
        AG -->|HTTP 80| NSG
    end
    GW --> AG
    VM1 --> NAT[mynat · natip]
    VM2 --> NAT
    NAT -->|Outbound| Packages[Ubuntu package repositories]
    Watcher[Network Watcher] -. IP flow verification .-> VM1
```

Application Gateway sends requests to healthy backends. The web subnet allows inbound TCP port 80 from the gateway subnet and denies other inbound traffic. NAT Gateway gives the VMs outbound internet access for package installation. Network Watcher evaluates traffic rules without forwarding requests.

## Verify the deployment

Run `bash lab.sh verify` to repeat these checks without recreating resources.

| Check | Expected result |
| --- | --- |
| Azure DNS | The first IPv4 address for `www` matches `gatewayip` |
| Network Watcher on vm1 | HTTP from `10.0.1.10` is allowed and SSH from `8.8.8.8` is denied |
| Gateway health | Both backend IPs report `Healthy` |
| HTTP request | The page returns `Welcome to vm1` or `Welcome to vm2` |

### Inspect DNS and send a request

`example.com` is a reserved demonstration domain. Creating a zone in Azure does not change its public DNS. Inspect the `www` A record and the `app` CNAME pointing to `www`, then use curl to direct just this request to the gateway.

```bash
az network dns record-set list -g "$RG" -z "$ZONE" -o table
ip=$(az network public-ip show -g "$RG" -n gatewayip --query ipAddress -o tsv)
curl --noproxy '*' --resolve "www.$ZONE:80:$ip" "http://www.$ZONE/"
```

For public name resolution, use a domain you control and delegate it to the Azure zone's name servers. The script leaves registrar settings unchanged.

### Inspect backend health and security rules

```bash
az network application-gateway show-backend-health -g "$RG" -n mygateway -o json
az network nsg rule list -g "$RG" --nsg-name webnsg -o table
```

If a backend is unhealthy, check whether cloud-init finished and Nginx responds locally. Replace `vm1` with `vm2` to inspect the other server.

```bash
az vm run-command invoke -g "$RG" -n vm1 --command-id RunShellScript \
  --scripts 'cloud-init status --long; systemctl is-active nginx; curl -fsS http://localhost/' \
  --query 'value[].message' -o tsv
```

## Troubleshooting

### Network Watcher stopped deployment before vm1

If you saw `'--resource-group' required when enabling new regions` after network creation, keep the same subscription and settings. From the repository directory run

```bash
git pull --ff-only
bash lab.sh resume
```

Use this only for the tagged lab that stopped at Network Watcher. The script checks the region, web subnet and absence of VMs before continuing. It reuses the network and any existing regional watcher. A new watcher goes into the lab group. Remaining resources incur charges. Run `bash lab.sh cleanup` when finished or if abandoning the lab.

### Other issues

| Symptom | Next step |
| --- | --- |
| Group already exists | Choose a fresh `RG` for deployment. For an existing lab, use `verify`. |
| VM size unavailable | Check regional quota and choose an available Ubuntu-compatible x64 `VM_SIZE`. Clean up any partial deployment before starting over. |
| IP flow verification fails | Check Network Watcher in the VM region, VM status and the rules on `webnsg`. |
| Fewer than two healthy backends | Check Nginx and NAT connectivity. Once initialization completes, rerun `bash lab.sh verify`. |
| Missing lab tag | Check your subscription and `RG`. The script requires the group tag `lab=azure-networking-lab-v1` for verification and cleanup. |

## Clean up

```bash
bash lab.sh cleanup
az group exists -n "$RG"
```

Review the resource list before typing the group name. **Cleanup deletes the entire group**, including any unrelated resources added later. A result of `false` confirms removal. Regional Network Watcher can remain enabled outside the group. Local SSH keys also remain.

