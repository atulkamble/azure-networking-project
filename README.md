# Azure Networking Project with AWS Route 53

How can one public web address serve pages from two private machines? In this lab, Azure Application Gateway receives each request and forwards it to a healthy Nginx web server.

```text
                          ┌── vm1 (10.0.2.4)
Browser → Public gateway ─┤
                          └── vm2 (10.0.2.5)
```

**One deployment, two DNS exercises.** Azure DNS hosts the practice zone. If you manage a public Route 53 domain, use the same gateway for real browser traffic in step 4. No second deployment is needed.

| Task | AWS | Azure equivalent |
| --- | --- | --- |
| Host public DNS records | Route 53 public hosted zone | Azure DNS public zone |
| Route HTTP to healthy servers | Application Load Balancer | Application Gateway |
| Run Linux servers | EC2 | Azure Virtual Machines |

[Compare DNS records, routing, charges and cleanup](GUIDE.md#route-53-and-azure-dns).

## Quick start

**First time? Try steps 1 and 2 for free.** You only need Git and Bash. Steps 3–5 use Azure and incur charges, even if deployment stops early.

### 1. Get the code

Use a Bash terminal or select **Bash** in [Azure Cloud Shell](https://shell.azure.com/). Run the commands in the same window.

```bash
git clone https://github.com/atulkamble/azure-networking-project.git
cd azure-networking-project
```

### 2. Practice offline

Predict which connection should pass. Should a web request from the gateway reach the server? Should a stranger on the internet be able to sign in over SSH?

```bash
bash test.sh demo
```

Read the four numbered checks. The demo uses simulated responses. The sample IP address won’t open a website.

| Check | What to look for | What it means |
| --- | --- | --- |
| 1. DNS | `www.example.com` points to the gateway | An A record connects a name to an IPv4 address. |
| 2. Network Watcher | Port 80 shows `Allow` and 22 shows `Deny` | The subnet rules allow web traffic from the gateway and block the simulated SSH request. |
| 3. Application Gateway | Both servers are healthy | Either server can receive a request. |
| 4. HTTP | `Welcome to vm2` | The page tells you which server answered. |

**You can stop here.** The demo creates nothing to clean up.

### 3. Deploy in Azure

**Switching regions after a failed deployment?** [Clean up the previous lab](#5-clean-up) first if you want to reuse its group name. Changing `REGION` leaves existing resources in place. East US and Standard_B2s are examples. Check pricing and quota for your subscription. Capacity can change.

In Azure Cloud Shell, repeat step 1 if you switched terminals. Check which subscription will be billed.

```bash
az account show --query '{Subscription:name, ID:id}' -o table
```

You need quota for two VMs and permission to create resource groups, networking resources, DNS zones and VMs, and enable Network Watcher. Choose an unused group name. Keep the group exclusively for this lab.

```bash
export RG=myrg REGION=eastus ZONE=example.com VM_SIZE=Standard_B2s
bash lab.sh deploy
```

Deployment runs verification automatically. Wait for all four checks. Skip `verify` if deployment stopped before DNS setup. If a step fails, see [troubleshooting](GUIDE.md#troubleshooting). Check for billable resources before leaving.

### 4. Try the website

Open the **HTTP link printed by your deployment**. You should see `Welcome to vm1` or `Welcome to vm2`. This is a public HTTP site, so keep sensitive data off it.

Try five separate requests. Can you identify the server that handled each one?

```bash
ip=$(az network public-ip show -g "$RG" -n gatewayip --query ipAddress -o tsv)
for i in {1..5}; do curl -fsS --max-time 10 "http://$ip/"; done
```

The same server may answer more than once. Run `bash lab.sh verify` to check both servers again. The demo domain `example.com` stays under its existing owner’s control. [Inspect the lab DNS records](GUIDE.md#inspect-dns-and-send-a-request) to see the address you configured.

#### Optional public website on AWS Route 53

Continue in this repository **after both Azure backends are healthy**. If you already deployed successfully, run `git pull --ff-only` and `bash lab.sh verify` with your original settings. Skip redeployment. For an incomplete lab, see [recovery steps](GUIDE.md#troubleshooting).

Use a terminal with Azure CLI and AWS CLI signed in, plus `jq`, `dig` and `curl`. On macOS, install missing tools with `brew install awscli jq` if needed. Check `aws sts get-caller-identity` and use only a public domain you control. Leave `ZONE=example.com` for the Azure exercise.

**Publish** the gateway IP in your existing AWS hosted zone. Replace the example domain if needed.

```bash
export DOMAIN=atulkamble.in
bash route53.sh publish
```

Review the AWS account, hosted zone and three records. At the prompt type **CREATE atulkamble.in** for this example. Existing conflicting records stop the entire change. Public DNS queries may incur charges.

**Test** both hostnames after DNS propagation.

```bash
bash route53.sh verify
```

Open `http://azure.atulkamble.in/` or `http://app.atulkamble.in/` using your own domain. Expect the same Nginx welcome page as the IP test. HTTPS requires a certificate and an HTTPS listener.

### 5. Clean up

**If you published Route 53 records, remove them first.** Keep the same `RG`, `DOMAIN`, subscription and AWS profile. Run this while the gateway IP still exists.

```bash
bash route53.sh remove
```

Type **DELETE atulkamble.in** for this example after reviewing the proposed removal. Wait for success and at least 300 seconds for cached DNS answers to expire. If removal fails, [check the records](GUIDE.md#route-53-and-azure-dns) before releasing the IP.

**Then remove Azure resources.** Start here if you skipped Route 53.

```bash
bash lab.sh cleanup
```

1. Review the list. **Cleanup deletes the entire resource group.**
2. When the script asks for the group name, type only **myrg** (or your chosen name) and press Enter. Do not paste a command here.
3. Wait for **Deleted myrg** and your normal terminal prompt. The script checks deletion automatically. If you see **Cancelled**, the resources remain billable. Repeat step 5 to try again.

To start over, return to step 3 and use `deploy`. Regional Network Watcher and local SSH keys may remain. In a new shell, restore your original subscription and group name before cleanup.

## Explore the project

- [Network diagram and troubleshooting](GUIDE.md) explains DNS, security rules, outbound internet access and backend health.
- [lab.sh](lab.sh) creates, checks and deletes the lab.
- [cloud-init.yaml](cloud-init.yaml) installs Nginx and puts the server name on each page.
- [test.sh](test.sh) runs the demo. Use `bash test.sh` for offline tests of deployment, verification and cleanup safeguards.
