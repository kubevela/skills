# Kubernetes MCP server

Checked against: see `../references/servers.yaml` (`kubernetes`).

Server: https://github.com/containers/kubernetes-mcp-server

## Required configuration for the investigation profile

Upstream configures runtime behaviour through a TOML file, not CLI flags. The reference
configuration is **read-only**, which exposes only tools annotated as read-only.
`disable_destructive` is a different, weaker setting that still allows some writes; the
investigation profile does not use it.

```toml
# kubernetes-mcp-server --config /etc/kubernetes-mcp-server/config.toml
read_only = true

# Reads are not safe to disclose. Deny the kinds that carry credentials and access policy.
[[denied_resources]]
group = ""
version = "v1"
kind = "Secret"

[[denied_resources]]
group = "rbac.authorization.k8s.io"
version = "v1"
kind = "Role"

[[denied_resources]]
group = "rbac.authorization.k8s.io"
version = "v1"
kind = "RoleBinding"

[[denied_resources]]
group = "rbac.authorization.k8s.io"
version = "v1"
kind = "ClusterRole"

[[denied_resources]]
group = "rbac.authorization.k8s.io"
version = "v1"
kind = "ClusterRoleBinding"
```

Run it under a kubeconfig or ServiceAccount limited to the namespaces in scope for the
investigation. If the server you are connected to exposes any write tool, the setup is
wrong: report it and do not use it.

## Access policy

Quoted from the SRE skill so this file is complete on its own:

1. **Prefer vela for Application-aware reads.** Resources listed by `explain_application`
   are read through `get_managed_resource`. Conditions on provisioner-owned resources
   (ACK, Config Connector, Crossplane, and other custom resources that write standard
   conditions) are read and interpreted through
   `diagnose_application`, which is the canonical provider-condition read; use
   `get_managed_resource` for the raw object when you need a field the diagnosis does
   not quote.
2. **Scoped Kubernetes cross-checks are allowed when vela's evidence is unavailable,
   stale or contradicted.** Read-only, limited to the namespace and objects in the
   handles, and recorded in your report as a fallback with the reason. One recorded
   exception: to establish endpoint provenance when `diagnose_application` is
   unavailable, you may read the provisioner controller's Deployment in whichever
   namespace it runs, found by the label `app.kubernetes.io/name=<service>-chart`, and
   nothing else there. Record that read and its namespace in the report as a fallback.
3. **Never mutate through the Kubernetes server.** The reference configuration runs it in
   true read-only mode, not merely non-destructive. If a write tool is present, the setup
   is wrong; say so and do not use it.
4. **Human approval gates stay with humans.** Never call `resume_workflow`,
   `suspend_workflow` or `terminate_workflow`, whether or not the user asks. Provide the
   command for a person to run.
5. **Read-only is not safe-to-disclose.** Secrets, credentials in environment variables,
   customer data in logs and sensitive annotations may come back from a read. Do not quote
   them. Summarise that they exist, and redact values in anything you write.

## Tools by intent

| Intent | Tool | Notes |
|---|---|---|
| Confirm the active context matches the handles | `configuration_view` | Before any other call |
| Node pressure or scheduling failures | `nodes_list`, `events_list` | Filter events by the namespace and pods from the handles; this is the right branch when pods never scheduled |
| Unmanaged objects in the namespace | `resources_list`, `resources_get` | Pass the cluster context from the handles when the server is multi-context |
| Pod state cross-check | `pods_list`, `pods_get` | Allowed under policy rule 2 when vela's view is stale or contradicted; record the fallback |
| Pod logs | `pods_log` | Allowed under policy rule 2 only when no observability server is loaded; otherwise use that server |

Tool names vary slightly between releases of this server. If a name here does not exist,
list the server's tools and pick the equivalent rather than guessing arguments. Report
the substitution.
