# Azure networking lab

Bash automation for [Atul Kamble’s lab](https://github.com/atulkamble/azure-networking-project).
Application Gateway routes public HTTP to two private Ubuntu Nginx servers.
A subnet security group allows inbound HTTP from the gateway subnet only.
NAT Gateway provides outbound access for package installation.

## Azure Cloud Shell (Bash)

Upload and extract the ZIP, then run these commands with a current Azure CLI.
You need VM quota and permissions for resource groups, compute, networking, DNS and Network Watcher.

```bash
cd azure-networking
az account show -o table
export RG=myrg REGION=centralindia ZONE=example.com VM_SIZE=Standard_B1s
bash lab.sh deploy
```

Deployment uses the active subscription and incurs charges. Choose an unused group
and keep it exclusive to this lab. The CLI may generate an SSH key pair in ~/.ssh.
The script enables regional Network Watcher, which can persist outside the group.
The dedicated gateway subnet is named appgwsubnet to avoid the reserved GatewaySubnet name.

Deployment runs verification automatically. It checks the www A record in Azure,
tests HTTP and SSH policy on vm1, waits for both backends and requests a page
using curl with a local DNS override. The app CNAME points to www. The demo
zone has no public delegation. Use the printed IP for browser testing.
This lab uses plain HTTP. Keep sensitive data off the servers.

## Recheck and remove

Keep the same environment variables. After a verification failure, inspect backend
health and retry verification. A partial deployment remains billable. To start over,
review and remove the lab group first.

```bash
az network application-gateway show-backend-health -g "$RG" -n mygateway
bash lab.sh verify
bash lab.sh cleanup
```

Cleanup lists resources and asks you to type the group name before deleting everything in it.
Run `bash test.sh` for offline simulated checks without Azure access.
