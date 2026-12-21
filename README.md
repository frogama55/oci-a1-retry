# oci-a1-retry

Retries creating an Oracle Cloud Always Free A1 instance (Tokyo) every 5 minutes until capacity is available,
then opens an issue and disables itself. The created VM bootstraps a Paper Minecraft server via `mc-init.sh`.

Secrets required: `OCI_USER`, `OCI_FINGERPRINT`, `OCI_TENANCY`, `OCI_KEY`, `OCI_AD`, `OCI_SUBNET`.
