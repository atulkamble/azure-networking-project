## Run the Azure Networking Project on your Mac

**GitHub:** [azure-networking-project](https://github.com/atulkamble/azure-networking-project)

Follow these steps in order.

### Step 1 — Install prerequisites

```bash
brew install azure-cli awscli jq
```

### Step 2 — Download the project

If already cloned:

```bash
cd azure-networking-project
git pull --ff-only
```

For a fresh installation:

```bash
git clone https://github.com/atulkamble/azure-networking-project.git
cd azure-networking-project
```

### Step 3 — Login to Azure and AWS

```bash
az login
az account show -o table
```

```bash
aws configure
aws sts get-caller-identity
```

Skip `aws configure` if your AWS credentials are already configured.

### Step 4 — Test offline (free)

```bash
bash test.sh demo
```

### Step 5 — Deploy Azure infrastructure

```bash
export RG=azure-networking-rg
export REGION=eastus
export VM_SIZE=Standard_B2s

bash lab.sh deploy
```

The script creates:

- Virtual Network and subnets
- Network Security Group
- NAT Gateway
- Two Ubuntu VMs with Nginx
- Application Gateway
- Network Watcher configuration

Wait for deployment and automatic verification to complete.

### Step 6 — Configure AWS Route 53

```bash
bash route53.sh publish
```

When prompted, type:

```text
CREATE atulkamble.in
```

### Step 7 — Verify the website

```bash
bash route53.sh verify
```

```bash
curl http://azure.atulkamble.in
curl http://app.atulkamble.in
```

Expected output:

```text
Welcome to vm1
```

or

```text
Welcome to vm2
```

### Step 8 — Clean up resources

Remove DNS records first.

```bash
bash route53.sh remove
```

When prompted, type:

```text
DELETE atulkamble.in
```

After successful removal, wait five minutes.

```bash
bash lab.sh cleanup
```

When prompted, type:

```text
azure-networking-rg
```

**Important:** Azure resources incur charges. VM availability depends on regional capacity. If deployment fails, resolve the error before proceeding to Route 53. Your previous `myrg` resource group may also still contain billable resources.
