#!/bin/bash
# One attempt to create the Always Free A1 Minecraft server. Exits 0 on capacity errors.
set -u
OCI="oci"
C="$OCI_TENANCY"; AD="$OCI_AD"; SUBNET="$OCI_SUBNET"
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEusYLxt2B68j3IgCMse8GDaFr8bOyZPl2g3RBFvXCWN minecraft-oracle' > key.pub
done_flag(){ echo "created=$1" >> "$GITHUB_OUTPUT"; }

n=$($OCI compute instance list -c "$C" --display-name minecraft-server \
      --query 'length(data[?"lifecycle-state"!=`TERMINATED`])' --raw-output) || { echo "::error::list failed (auth/config?)"; exit 1; }
n=${n:-0}  # oci prints nothing when the list is empty
if [ "$n" != "0" ]; then echo "minecraft-server already exists"; done_flag already; exit 0; fi

IMG=$($OCI compute image list -c "$C" --operating-system "Canonical Ubuntu" --operating-system-version "24.04" \
      --shape VM.Standard.A1.Flex --sort-by TIMECREATED --sort-order DESC --limit 1 --query 'data[0].id' --raw-output) \
      || { echo "::error::image lookup failed"; exit 1; }

for cfg in '{"ocpus":2,"memoryInGBs":12}' '{"ocpus":1,"memoryInGBs":6}'; do
  out=$($OCI compute instance launch --availability-domain "$AD" -c "$C" --shape VM.Standard.A1.Flex \
        --shape-config "$cfg" --image-id "$IMG" --subnet-id "$SUBNET" --assign-public-ip true \
        --display-name minecraft-server --ssh-authorized-keys-file key.pub --user-data-file mc-init.sh 2>&1)
  if echo "$out" | grep -q '"lifecycle-state"'; then echo "SUCCESS $cfg"; done_flag "$cfg"; exit 0; fi
  msg=$(echo "$out" | grep -o '"message": "[^"]*"' | head -1)
  echo "fail $cfg: $msg"
  if ! echo "$out" | grep -qi 'capacity\|TooManyRequests'; then echo "::error::unexpected error: $msg"; exit 1; fi
  sleep 15
done
