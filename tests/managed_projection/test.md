# Managed backing data is opaque

Source cannot project a managed handle's control pointer. A raw backing pointer
would discard the ownership information required to keep returned views alive.
