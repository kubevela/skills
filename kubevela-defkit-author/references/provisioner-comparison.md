# Comparing provisioners on request

Source: guidance for the kubevela-defkit-author skill, moved from its `SKILL.md`; it
depends on no upstream artifact or version. It covers AWS and GCP, the clouds the skill
supports.


The default stays ACK for AWS and Config Connector for GCP, but when the user asks how
the provisioners compare for a resource, extend the coverage table with one column per
candidate instead of arguing in prose, including one column per Crossplane provider that
serves the resource:

| Cloud API lever | ACK or Config Connector CRD field (<controller:version>) | Crossplane CRD field (<provider:version>) | Definition parameter |
|---|---|---|---|

Build each candidate's column as for the coverage summary: from the installed CRD, else
from the candidate's published CRDs at a release looked up as "Missing controllers and
packages" in `SKILL.md` describes, never from memory, marked "not installed, not server-checked". One API reference supplies the
lever rows for every column, so the table shows which levers each controller reaches.
Present it and let the user decide; the default changes only when they say so, and a
switch is recorded in the module docs with the table that justified it.
