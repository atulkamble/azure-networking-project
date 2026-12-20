# Azure networking for atulkamble.in

Build a website served by two private Ubuntu machines. **AWS Route 53** tells the browser where to connect. **Azure Application Gateway** receives the request and chooses a healthy Nginx server. The page tells you which server answered.

[Start the lab](#quick-start) · [Network diagram](GUIDE.md#how-traffic-flows) · [Compare DNS services](GUIDE.md#route-53-and-azure-dns) · [Recover a failed deployment](GUIDE.md#troubleshooting) · [Clean up](#6-clean-up)

## Architecture

```mermaid
flowchart TD
    B["Browser"] -. "1 · Look up the hostname" .-> R["DNS resolver"]
    R -. "Ask on a cache miss" .-> D["AWS Route 53<br/>atulkamble.in"]
    D -. "DNS records" .-> R
    R -. "2 · Return gateway IP" .-> B
    B -->|"3 · HTTP on port 80"| G["Azure Application Gateway<br/>Static public IP"]
    G -->|"4 · Select one healthy server"| A["vm1 · 10.0.2.4<br/>Welcome to vm1"]
    G -->|"or"| C["vm2 · 10.0.2.5<br/>Welcome to vm2"]
    classDef aws fill:#fff3da,stroke:#ba7100,color:#542e00
    classDef azure fill:#e2f1ff,stroke:#1672bf,color:#083b69
    classDef server fill:#e0f5eb,stroke:#178257,color:#084c33
    class D aws
    class G azure
    class A,C server
```

Dotted arrows show DNS lookups. Solid arrows show web requests. Both **azure.atulkamble.in** and **app.atulkamble.in** reach the same gateway. The root domain stays unchanged.

## Quick start

**Practice for free** with steps 1 and 2. **Deploy live** with steps 3–6. Azure charges can start even if deployment fails. Route 53 charges may also apply. This lab uses public HTTP. Keep private data off the site.

### 1. Get the project

Open a terminal with Git and Bash. For a new checkout, run

```bash
git clone https://github.com/atulkamble/azure-networking-project.git
cd azure-networking-project
```

Already cloned it? Open the project folder and run `git pull --ff-only` instead. Stay in this folder for the rest of the lab.

### 2. Practice offline

```bash
bash test.sh demo
```

Predict which connection should pass. The simulated gateway can reach port 80. An internet SSH request to port 22 is denied. The demo ends with `Welcome to vm2`. Its sample URL is fictional. **You can stop here without cleanup.**

### 3. Deploy in Azure

Use one terminal with Azure CLI, AWS CLI, Bash, jq, dig and curl. On macOS install missing tools with Homebrew, for example `brew install azure-cli awscli jq`. Sign in with `az login` and your configured AWS profile or SSO. Verify both accounts before continuing.

```bash
az account show --query '{Subscription:name, ID:id}' -o table
aws sts get-caller-identity --query Account --output text
```

You need quota for two VMs, permissions to create the resource group, network and VMs, and access to Network Watcher. The AWS account must manage the public [atulkamble.in hosted zone](GUIDE.md#route-53-checks-and-recovery).

**New lab** — choose an unused group and check regional pricing and capacity. Keep this group exclusive to the lab.

```bash
export RG=myrg REGION=eastus VM_SIZE=Standard_B2s
bash lab.sh deploy
```

**Returning to a lab** — restore the original settings. If deployment completed, run `bash lab.sh verify` instead of deploying again. If it stopped early, [check your recovery options](GUIDE.md#troubleshooting). Changing the region does not move existing resources.

**Checkpoint** — wait for `Both backends healthy` and either welcome message. Open the printed HTTP address. The script tests the gateway directly before any public DNS change.

### 4. Publish the two names

```bash
bash route53.sh publish
```

Review the account, zone and proposed changes. At the prompt type only **CREATE atulkamble.in** and press Enter. Wait for `Published`. The script refuses conflicting records.

| Record | Type | Purpose |
| --- | --- | --- |
| azure.atulkamble.in | A | Points to the Azure gateway IPv4 address |
| app.atulkamble.in | CNAME | Points to azure.atulkamble.in |
| _azure-lab.azure.atulkamble.in | TXT | Identifies the lab and IP for cleanup |

### 5. Test the public website

```bash
bash route53.sh verify
```

Expect both names to resolve to the gateway IP and return a welcome message. Try [azure.atulkamble.in](http://azure.atulkamble.in/) and [app.atulkamble.in](http://app.atulkamble.in/) over HTTP. HTTPS requires a certificate and listener.

**Practice** — can you identify which VM answered each request?

```bash
for i in {1..5}; do curl -fsS --max-time 10 http://app.atulkamble.in/; done
```

A server can answer more than once. Check [backend health](GUIDE.md#inspect-backend-health-and-security-rules) to confirm both are available. If the gateway IP works but the names fail, [check DNS](GUIDE.md#inspect-dns-and-send-a-request).

### 6. Clean up

**First remove published DNS records.** Skip this part only if no records were created. Keep the original subscription, group and AWS profile selected.

```bash
bash route53.sh remove
```

Review the changes and type only **DELETE atulkamble.in**. Wait for `Removed`, then allow at least **five minutes** for cached records to expire. If removal fails, [resolve the DNS issue](GUIDE.md#route-53-checks-and-recovery) before releasing the IP.

**Then delete the Azure lab.** Run this command on its own.

```bash
bash lab.sh cleanup
```

Review the list. **Every resource in the group will be deleted.** Type only the displayed group name, such as **myrg**, and press Enter. A pasted shell command cancels deletion. Wait for `Deleted myrg` before reusing the name. [Check interrupted cleanup](GUIDE.md#clean-up).

## Project files

| File | What it does |
| --- | --- |
| [lab.sh](lab.sh) | Deploys, resumes, verifies and removes Azure resources |
| [cloud-init.yaml](cloud-init.yaml) | Installs Nginx and writes each VM’s name to the page |
| [route53.sh](route53.sh) | Publishes, verifies and removes the three lab records |
| [test.sh](test.sh) | Runs the demo or offline regression tests with `bash test.sh`. Install jq for DNS change tests. |
| [GUIDE.md](GUIDE.md) | Explains the architecture, access rules and recovery steps |
