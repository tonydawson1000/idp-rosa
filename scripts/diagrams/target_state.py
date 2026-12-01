"""Target-state (phase 3) architecture of the ROSA HCP installs in the ROSATrial AWS account.

Diagram as code with the `diagrams` library (AWS icon set), the same engine AWS's Diagram MCP server uses.
Sources of truth: ADR-0015 (network address plan), ADR-0016 (sizing), ADR-0004 (layers), ADR-0007 (coexistence).
Regenerate with `make diagrams` after changing any of those; see docs/architecture/target-state.md.

No account ids, emails or secrets belong in this file: the repo is public.
"""

import os

from diagrams import Cluster, Diagram, Edge
from diagrams.aws.compute import EC2, EC2AutoScaling
from diagrams.aws.cost import Budgets
from diagrams.aws.general import User, Users
from diagrams.aws.network import (
    ElbNetworkLoadBalancer,
        NATGateway,
    Privatelink,
    TransitGateway,
)
from diagrams.aws.security import IAMRole, SecretsManager
from diagrams.aws.storage import SimpleStorageServiceS3Bucket
from diagrams.generic.os import RedHat
from diagrams.onprem.iac import Terraform

OUT = os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "..", "docs", "architecture", "img", "target-state"
)

GRAPH = {
    "fontsize": "22",
    "pad": "0.4",
    "nodesep": "0.3",
    "ranksep": "0.7",
    "dpi": "72",
    "splines": "spline",
    "compound": "true",
}
NODE = {"fontsize": "11"}

# Cluster (box) styles: AWS account / region / VPC / subnet colours as in the AWS architecture icon guidance.
ACCOUNT = {"bgcolor": "#ffffff", "pencolor": "#e7157b", "fontsize": "16", "style": "rounded"}
REGION = {"bgcolor": "#ffffff", "pencolor": "#00a4a6", "fontsize": "14", "style": "dashed"}
VPC = {"bgcolor": "#f2f9ee", "pencolor": "#7aa116", "fontsize": "13"}
PUBLIC = {"bgcolor": "#e9f3e6", "pencolor": "#7aa116", "fontsize": "11"}
PRIVATE = {"bgcolor": "#e6f2f8", "pencolor": "#147eba", "fontsize": "11"}
SHARED = {"bgcolor": "#f7f7f7", "pencolor": "#545b64", "fontsize": "13"}
REDHAT = {"bgcolor": "#fdecea", "pencolor": "#ee0000", "fontsize": "16", "style": "rounded"}
UNTOUCHED = {"bgcolor": "#eeeeee", "pencolor": "#999999", "fontsize": "12", "style": "dashed", "fontcolor": "#666666"}
IAMBOX = {"bgcolor": "#f2f9ee", "pencolor": "#f2f9ee", "fontsize": "10", "fontcolor": "#666666"}
FUTURE = {"bgcolor": "#ffffff", "pencolor": "#999999", "fontsize": "12", "style": "dashed", "fontcolor": "#666666"}

PRIVATELINK = Edge(color="#ee0000", style="bold", label="PrivateLink")
FUTURE_EDGE = Edge(color="#999999", style="dashed")


def rosa_vpc(name, label, vpc_cidr, private_cidr, public_cidr, pools, schedule):
    """One environment: VPC (20-network) + cluster IAM (30) + cluster workers (40). Returns (ingress, endpoint, pool0)."""
    with Cluster(f"VPC idp-{name}  {vpc_cidr}\n{label}\n{schedule}", graph_attr=VPC):
        with Cluster(f"public {public_cidr}", graph_attr=PUBLIC):
            nlb = ElbNetworkLoadBalancer("ingress NLB")
            nat = NATGateway("NAT + EIP")
        with Cluster(f"private {private_cidr}", graph_attr=PRIVATE):
            endpoint = Privatelink("HCP API\nendpoint")
            nodes = [(EC2AutoScaling if autoscale else EC2)(pool_label) for pool_label, autoscale in pools]
        with Cluster(f"{name}: stacks 30 + 40", graph_attr=IAMBOX):
            iam = IAMRole(f"operator roles\nidp-{name}-*")
            secret = SecretsManager("admin password")
        nlb >> Edge(style="dotted", color="#545b64") >> nodes[0]
        nodes[0] >> Edge(style="dotted", color="#545b64") >> nat
        nodes[0] >> Edge(style="invis") >> iam
    return nlb, endpoint, nodes[0]


with Diagram(
    "idp-rosa target state: ROSA HCP in ROSATrial (eu-west-2)",
    filename=OUT,
    outformat="png",
    show=False,
    direction="TB",
    graph_attr=GRAPH,
    node_attr=NODE,
):
    engineer = User("platform engineer\n(make + scripts/tf.sh)")
    developers = Users("developers")

    with Cluster("Red Hat (OCM, Red Hat's AWS account)", graph_attr=REDHAT):
        hcp = RedHat("hosted control planes\nsandbox | platform | workloads\n(multi-AZ, Red Hat-managed)")
        ocm = RedHat("OpenShift Cluster Manager\n+ managed OIDC configs")

    with Cluster("AWS account ROSATrial (Control Tower member)", graph_attr=ACCOUNT):
        with Cluster("account-wide (stacks 00-bootstrap, 10-account-roles)", graph_attr=SHARED):
            tf = Terraform("Terraform 1.14\nrhcs + aws providers")
            state = SimpleStorageServiceS3Bucket("state bucket\n+ access-log bucket")
            acct_roles = IAMRole("account roles\nidp-HCP-ROSA-*")
            budget = Budgets("AWS Budget\n$1,500/month")
            tf >> state
            acct_roles - Edge(style="invis") - budget

        with Cluster("eu-west-2: single AZ (eu-west-2a), one NAT gateway per VPC, VPC flow logs on", graph_attr=REGION):
            plat_nlb, plat_ep, plat_node = rosa_vpc(
                "platform",
                "IDP platform cluster: Developer Hub, GitOps, Pipelines",
                "10.64.0.0/20",
                "10.64.0.0/22",
                "10.64.12.0/24",
                [("default pool 2 x m6a.xlarge\nDeveloper Hub, Argo CD", False), ("ci pool\nm6a.xlarge 0->2\ntaint pool=ci", True)],
                "24x7, to confirm",
            )
            work_nlb, work_ep, work_node = rosa_vpc(
                "workloads",
                "non-prod workload cluster",
                "10.65.0.0/20",
                "10.65.0.0/22",
                "10.65.12.0/24",
                [("default pool\n2 x m6a.xlarge", False), ("apps pool\nm6a.xlarge 0->3\nwhen apps arrive", True)],
                "24x7, to confirm",
            )
            sand_nlb, sand_ep, sand_node = rosa_vpc(
                "sandbox",
                "daily-cycled sandbox",
                "10.67.0.0/20",
                "10.67.0.0/22",
                "10.67.12.0/24",
                [("default pool\n2 x m6a.xlarge", False)],
                "destroyed and recreated daily",
            )

            with Cluster("future option: network services 10.64.240.0/20", graph_attr=FUTURE):
                tgw = TransitGateway("Transit Gateway\n(private API, on-prem)")

            with Cluster("pre-existing, never touched (ADR-0007)\nrosa-vpc 10.0.0.0/16", graph_attr=UNTOUCHED):
                demo = RedHat("rosa-demo1\nManagedOpenShift-* roles")

    # Control plane <-> workers in each VPC
    for ep in (plat_ep, work_ep, sand_ep):
        hcp >> PRIVATELINK >> ep

    # Provisioning path
    engineer >> Edge(label="make plan / apply", color="#545b64") >> tf
    tf >> Edge(label="RHCS service account", color="#ee0000") >> ocm
    ocm >> hcp
    acct_roles >> Edge(style="dashed", color="#ee0000", label="STS assume-role") >> hcp

    # GitOps: Argo CD on platform deploys to workloads (and can manage sandbox)
    plat_node >> Edge(label="Argo CD -> workloads API\n(public today)", color="#ef7b4d", style="bold", constraint="false") >> hcp
    developers >> Edge(label="Developer Hub portal", color="#147eba") >> plat_nlb

    # Future private connectivity
    plat_node >> FUTURE_EDGE << tgw
    work_node >> FUTURE_EDGE << tgw
