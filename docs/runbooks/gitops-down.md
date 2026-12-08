# Runbook: GitOps down

**When:** to rehearse the GitOps bootstrap without rebuilding the cluster, or before an operator upgrade. Not needed
before `make cluster-down`: destroying the cluster deletes nothing inside it first, so nothing cascades.
**Layer:** GitOps ([ADR-0020](../adr/0020-gitops-bootstrap.md)), not Terraform.

**What is lost:** Argo CD (instance, Applications, every project), the OpenShift GitOps operator, and the bootstrap's
controller roles and admission policy.
**What is kept:** everything Argo CD deployed, now unmanaged, and the AWS resources behind any Crossplane resources
([ADR-0019](../adr/0019-keep-crossplane-resources-across-rebuilds.md)); the Argo CD and OLM CRDs; `crossplane-system` and Crossplane's runtime configuration (Crossplane keeps running,
unmanaged; `make crossplane-down` detaches it). The next
`make gitops-up` adopts what is already running.

## Steps

1. Load your environment and log in to AWS ([Logging in](../getting-started/workstation-setup.md#logging-in)).
2. Dry run: `make gitops-down`. It logs in, shows the current state and lists what it will do. Nothing changes.
3. Check the list. If any Application shows finalizers, stop and find out why: they must not exist (ADR-0020).
4. `make gitops-down CONFIRM_GITOPS_DOWN=yes`. It:
    1. turns off automated sync, root application first;
    2. removes ApplicationSets, keeping their Applications;
    3. removes finalizers from Applications;
    4. deletes each Application, checking first that it has no finalizer, orphaning what it deployed;
    5. deletes every project and the Argo CD instance, while the operator can still clean it up;
    6. removes the operator;
    7. clears any Argo CD instance the operator recreated before it stopped (its cleanup finalizer would otherwise
       block the namespace forever) and that instance's cluster roles. This is safe because no Applications remain;
    8. removes the bootstrap's `idp-argocd-controller-*` roles and the `idp-argocd-rbac-guardrails` admission policy;
    9. deletes the `openshift-gitops` and `openshift-gitops-operator` namespaces.

Takes under a minute.

## Verify

1. `make gitops-status` shows the operator as not installed and no Applications.
2. What Argo CD deployed is still there, for example `oc get configmap cluster-info -n idp-system` (after
   `make cluster-login`).

## If it fails

| Symptom | Likely cause | Action |
|---|---|---|
| `finalizers still present, refusing to delete anything` | Something re-added a finalizer | `make gitops-status`; remove the finalizer's source in `idp-gitops`, then re-run |
| A namespace stays `Terminating` | An object in it has a finalizer whose controller is gone | `oc get all -n <namespace>`; look for objects with `metadata.finalizers`. Never delete CRDs to unblock it |
| `openshift-gitops` stays `Terminating`, condition mentions `argoproj.io/finalizer` | An Argo CD instance outlived the operator (step 7 didn't run, for example after a timeout) | Re-run `make gitops-down CONFIRM_GITOPS_DOWN=yes`: it is idempotent and step 7 clears it |
