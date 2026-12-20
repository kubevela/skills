# Comparing provisioners on request


The default stays ACK for AWS and Config Connector for GCP, but when the user asks how
the provisioners compare for a resource, extend the coverage table with one column per
candidate instead of arguing in prose:

| Cloud API lever | ACK or Config Connector CRD field (<controller:version>) | Crossplane CRD field (<provider:version>) | Definition parameter |
|---|---|---|---|

Build each candidate's column as for the coverage summary: from the installed CRD, else
from the candidate's published CRDs at the latest release compatible with the running
cluster, marked "not installed, not server-checked". One API reference supplies the
lever rows for every column, so the table shows which levers each controller reaches.
Present it and let the user decide; the default changes only when they say so, and a
switch is recorded in the module docs with the table that justified it.
