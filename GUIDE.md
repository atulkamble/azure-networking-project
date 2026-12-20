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

### Changing region after SkuNotAvailable

If Azure rejected the size before creating vm1, you can change `VM_SIZE` and run `bash lab.sh resume` in the same region with the original settings. If switching regions, [clean up](#clean-up) the previous group first or use an unused name. A separate group leaves the old resources billable.

After confirmed deletion, follow [step 3](README.md#3-deploy-in-azure) for a fresh deployment. The example explicitly selects East US and Standard_B2s. Without environment variables the script still defaults to Central India and Standard_B1s. A missing DNS zone after a failed VM deployment is expected. Resolve the VM error first.

### Other issues

| Symptom | Next step |
| --- | --- |
| Group already exists | Choose a fresh `RG` for deployment. For an existing lab, use `verify`. |
| VM size unavailable | Check regional quota and choose an available Ubuntu-compatible x64 `VM_SIZE`. Clean up any partial deployment before starting over. |
| IP flow verification fails | Check Network Watcher in the VM region, VM status and the rules on `webnsg`. |
| Fewer than two healthy backends | Check Nginx and NAT connectivity. Once initialization completes, rerun `bash lab.sh verify`. |
| Missing lab tag | Check your subscription and `RG`. The script requires the group tag `lab=azure-networking-lab-v1` for verification and cleanup. |

## Clean up

Run this command by itself in the project folder with the original subscription and group selected.

```bash
bash lab.sh cleanup
```

Review the resource list. **Every resource in the group will be deleted.** At the confirmation prompt, type only the displayed name (for example, **myrg**) and press Enter. A shell command here cancels cleanup. If canceled, start cleanup again.

Wait for the deletion confirmation. If interrupted, run this separate check at your normal terminal prompt.

```bash
az group exists -n "$RG"
```

Only `false` confirms removal. Regional Network Watcher and local SSH keys may remain.
