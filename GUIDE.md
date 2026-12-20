# Inside the atulkamble.in lab

[Run the six steps](README.md#quick-start) · [Troubleshooting](#troubleshooting) · [Clean up](#clean-up)

## How traffic flows

### Azure network layout

```mermaid
flowchart TB
    User["Browser after DNS lookup"] -->|"HTTP 80"| IP["gatewayip · Static public IP"]
    subgraph VNet["myvnet · 10.0.0.0/16"]
        subgraph Front["appgwsubnet · 10.0.1.0/24"]
            GW["mygateway · Application Gateway<br/>Standard_v2 · Capacity 2"]
        end
        subgraph Back["websubnet · 10.0.2.0/24"]
            V1["vm1 · Nginx<br/>10.0.2.4"]
            V2["vm2 · Nginx<br/>10.0.2.5"]
            NSG["webnsg · Subnet security rules"]
        end
        GW -->|"HTTP and probes"| V1
        GW -->|"HTTP and probes"| V2
        NSG -. "applies to" .-> V1
        NSG -. "applies to" .-> V2
    end
    IP --> GW
    NW["Network Watcher"] -. "checks vm1 rules" .-> V1
    V1 -->|"Outbound"| NAT["mynat · NAT Gateway<br/>Public IP · natip"]
    V2 -->|"Outbound"| NAT
    NAT --> Repo["Ubuntu package repositories"]
    classDef ingress fill:#e2f1ff,stroke:#1672bf,color:#083b69
    classDef backend fill:#e0f5eb,stroke:#178257,color:#084c33
    classDef policy fill:#f0eaff,stroke:#7658b7,color:#40236d
    class GW,IP ingress
    class V1,V2 backend
    class NSG,NW policy
```

- **Inbound traffic** uses `gatewayip`. The two VMs have private IPs. The gateway probes each server and forwards requests to healthy servers.
- **Outbound traffic** uses `natip`. During first boot, [cloud-init](cloud-init.yaml) downloads Nginx through NAT Gateway. DNS must point to `gatewayip`.
- **Dotted lines** show security rules and diagnostics. The network security group (NSG) allows TCP port 80 from the gateway subnet at priority 100 and denies other inbound traffic at priority 200. Network Watcher simulates the rule decisions on vm1.

### One request from lookup to response

```mermaid
sequenceDiagram
    participant B as Browser
    participant R as Resolver
    participant D as AWS Route 53
    participant G as Azure gateway
    participant V as Healthy VM
    B->>R: Look up app.atulkamble.in
    opt Records missing from cache
        R->>D: Resolve app and its target
        D-->>R: CNAME to azure.atulkamble.in and A record
    end
    R-->>B: Gateway IPv4 address
    B->>G: HTTP GET / on port 80
    G->>V: Forward request
    V-->>G: Welcome to vm1 or vm2
    G-->>B: HTTP 200 and page
```

The resolver can reuse cached records. The gateway chooses a backend for the request. A DNS lookup never selects a VM.

### Deployment and recovery

```mermaid
flowchart TD
    Start["Check accounts and settings"] --> State{"Azure lab state"}
    State -->|New group| Deploy["lab.sh deploy"]
    State -->|Network ready and no VMs| Resume["Fix the cause, then lab.sh resume"]
    State -->|Complete| Verify["lab.sh verify"]
    State -->|Other partial deployment| Stop["Inspect resources before retrying"]
    Deploy --> Check{"Both backends healthy?"}
    Resume --> Check
    Verify --> Check
    Check -->|No| Stop
    Check -->|Yes| Publish["Publish Route 53 records once"]
    Publish --> Test["Verify both public names"]
    Test --> Remove["Remove lab DNS records"]
    Remove --> Wait["Wait at least five minutes"]
    Wait --> Delete["Delete Azure lab group"]
```

Already published? Go straight to [public verification](README.md#5-test-the-public-website). If you stop before publication, skip DNS removal after confirming no lab records exist.

## Route 53 and Azure DNS

The browser asks a resolver for the gateway address. After resolution the browser connects directly to Azure Application Gateway. DNS providers never forward the HTTP request. Route 53 is the sole DNS provider. Azure DNS is included here for comparison only.

| Feature | AWS Route 53 | Azure DNS |
| --- | --- | --- |
| Zone | Existing public `atulkamble.in` | Equivalent service would be an Azure public DNS zone |
| A record | `azure.atulkamble.in` → gateway IPv4 | Equivalent A record set |
| CNAME | `app.atulkamble.in` → `azure.atulkamble.in` | Equivalent CNAME record set |
| Public resolution | Registrar delegates to AWS nameservers | Would require delegation to Azure nameservers |
| Routing | Simple records here. Route 53 also offers weighted, latency and failover policies. | Azure DNS hosts records. Azure Traffic Manager adds DNS-based traffic routing and endpoint monitoring. |
| Charges | Hosted zones and applicable queries | Hosted zones and queries |

The scripts leave the zone apex, NS and SOA records unchanged. No Azure DNS zone is provisioned.

### Route 53 checks and recovery

Use [the same deployment steps](README.md#quick-start). AWS permissions include `route53:ListHostedZonesByName`, `route53:GetHostedZone`, `route53:ChangeResourceRecordSets` and `route53:GetChange`. Limit changes to your chosen zone and lab records. Use a local AWS profile or SSO. Keep credentials out of Git.

- Publication checks the gateway page and compares the public NS response from Cloudflare's resolver with the AWS nameserver set. A mismatch, private zone, or duplicate matching public zones stops publication.
- The script creates an A record, a CNAME and a TXT marker at `_azure-lab.azure.atulkamble.in` in one batch with a 300-second TTL. It uses CREATE to prevent overwrites. An existing wildcard can be shadowed by these explicit names.
- If the change waiter times out, check the change ID in Route 53 before retrying. A successful change may still be cached locally as a missing name. Retry verification later.
- Removal requires all three records to match the original IP, TTL and values. If they changed or Azure was already deleted, inspect the hosted zone in AWS and manually remove only confirmed lab records. A stale A record may send traffic to a future owner of the IP.

## Verify the deployment

Run `bash lab.sh verify` to repeat these checks without recreating resources.

| Check | Expected result |
| --- | --- |
| Gateway | curl uses the gateway IP for `azure.atulkamble.in` before publication |
| Network Watcher on vm1 | HTTP from `10.0.1.10` is allowed and SSH from `8.8.8.8` is denied |
| Gateway health | Both backend IPs report `Healthy` |
| HTTP request | The page returns `Welcome to vm1` or `Welcome to vm2` |

### Inspect DNS and send a request

After publication, check both records and test the website through public DNS.

```bash
dig +short azure.atulkamble.in A
dig +short app.atulkamble.in CNAME
bash route53.sh verify
```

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

Use resume only when the lab network is complete and no VM exists. The script checks the region, web subnet and absence of VMs before continuing. It reuses the network and any existing regional watcher. A new watcher goes into the lab group. Remaining resources incur charges. Run `bash lab.sh cleanup` when finished or if abandoning the lab.

### Changing region after SkuNotAvailable

If Azure rejected the size before creating vm1, you can change `VM_SIZE` and run `bash lab.sh resume` in the same region with the original settings. If switching regions, [clean up](#clean-up) the previous group first or use an unused name. A separate group leaves the old resources billable.

After confirmed deletion, follow [step 3](README.md#3-deploy-in-azure) for a fresh deployment. The example explicitly selects East US and Standard_B2s. Without environment variables the script still defaults to Central India and Standard_B1s.

### Identify the failed step

Restore the same subscription, AWS profile, `RG`, `REGION` and `VM_SIZE` from your deployment. Inspect the resources before choosing a recovery path.

```bash
az resource list -g "$RG" -o table
az vm list -g "$RG" -o table
```

If only one VM exists, `resume` will stop. Inspect the failure and use [ordered cleanup](README.md#6-clean-up) before a fresh deployment. A failed Azure deployment can still incur charges.

### Other issues

| Symptom | Next step |
| --- | --- |
| Group already exists | Choose a fresh `RG` for deployment. For a completed lab, use `verify`. For a partial lab, follow the recovery diagram. |
| VM size unavailable | Check regional quota and choose an available Ubuntu-compatible x64 `VM_SIZE`. Clean up any partial deployment before starting over. |
| IP flow verification fails | Check Network Watcher in the VM region, VM status and the rules on `webnsg`. |
| Fewer than two healthy backends | Check Nginx and NAT connectivity. Once initialization completes, rerun `bash lab.sh verify`. |
| Missing lab tag | Check your subscription and `RG`. The script requires the group tag `lab=azure-networking-lab-v1` for verification and cleanup. |

## Clean up

If published, run `bash route53.sh remove` first. Confirm removal and wait at least 300 seconds before releasing the gateway IP.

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
