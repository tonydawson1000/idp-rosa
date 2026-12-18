"""Target-state architecture of the ROSA HCP installs (diagram as code).

Drawn with the `diagrams` library, using AWS's OFFICIAL Architecture Icons package (pinned release below) for
every AWS service, resource and group, including "Red Hat OpenShift Service on AWS". The package is downloaded
on first run, checked against its SHA-256 and cached in .cache/aws-icons/ (git-ignored): AWS's icon terms allow
using the icons in diagrams, not redistributing them, so the icons themselves are never committed.

Sources of truth: ADR-0015 (network plan), ADR-0016 (sizing), ADR-0004 (layers), ADR-0007 (coexistence).
Regenerate with `make diagrams` (macOS, Linux, Windows via WSL2); see docs/architecture/target-state.md.
No account ids, emails or secrets belong in this file.
"""

import hashlib
import os
import sys
import urllib.request
import zipfile

from diagrams import Cluster, Diagram, Edge
from diagrams.custom import Custom
from diagrams.generic.os import RedHat
from diagrams.onprem.iac import Terraform

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OUT = os.path.join(ROOT, "docs", "architecture", "img", "target-state")

# ---- Official AWS Architecture Icons (https://aws.amazon.com/architecture/icons/) -----------------------------
ICON_RELEASE = "07312026"
ICON_URL = (
    "https://d1.awsstatic.com/onedam/marketing-channels/website/public/shared/architecture-icon-release/"
    "Icon-package_07312026.5846e92413caa21490223536cc97f1269e44fa92.zip"
)
ICON_SHA256 = "d2d166c453526471749d520e0db022c459abef759d2946cf2dd1d1c992dc6526"
CACHE = os.path.join(ROOT, ".cache", "aws-icons", ICON_RELEASE)

SVC = f"Architecture-Service-Icons_{ICON_RELEASE}/"
RES = f"Resource-Icons_{ICON_RELEASE}/"
GRP = f"Architecture-Group-Icons_{ICON_RELEASE}/"
ICONS = {
    "rosa": SVC + "Arch_Containers/64/Arch_Red-Hat-OpenShift-Service-on-AWS_64.png",
    "ec2": SVC + "Arch_Compute/64/Arch_Amazon-EC2_64.png",
    "asg": SVC + "Arch_Compute/64/Arch_Amazon-EC2-Auto-Scaling_64.png",
    "secrets": SVC + "Arch_Security-Identity/64/Arch_AWS-Secrets-Manager_64.png",
    "budgets": SVC + "Arch_Cloud-Financial-Management/64/Arch_AWS-Budgets_64.png",
    "tgw": SVC + "Arch_Networking-Content-Delivery/64/Arch_AWS-Transit-Gateway_64.png",
    "nat": RES + "Res_Networking-Content-Delivery/Res_Amazon-VPC_NAT-Gateway_48.png",
    "nlb": RES + "Res_Networking-Content-Delivery/Res_Elastic-Load-Balancing_Network-Load-Balancer_48.png",
    "endpoint": RES + "Res_Networking-Content-Delivery/Res_Amazon-VPC_Endpoints_48.png",
    "flowlogs": RES + "Res_Networking-Content-Delivery/Res_Amazon-VPC_Flow-Logs_48.png",
    "role": RES + "Res_Security-Identity/Res_AWS-Identity-Access-Management_Role_48.png",
    "bucket": RES + "Res_Storage/Res_Amazon-Simple-Storage-Service_Bucket_48.png",
    "user": RES + "Res_General-Icons/Res_48_Light/Res_User_48_Light.png",
    "users": RES + "Res_General-Icons/Res_48_Light/Res_Users_48_Light.png",
    "g_account": GRP + "AWS-Account_32.png",
    "g_region": GRP + "Region_32.png",
    "g_vpc": GRP + "Virtual-private-cloud-VPC_32.png",
    "g_public": GRP + "Public-subnet_32.png",
    "g_private": GRP + "Private-subnet_32.png",
}


def fetch_icons():
    """Download (once), verify and extract only the icons this diagram uses. Returns {key: local path}."""
    paths = {k: os.path.join(CACHE, os.path.basename(v)) for k, v in ICONS.items()}
    if all(os.path.exists(p) for p in paths.values()):
        return paths
    os.makedirs(CACHE, exist_ok=True)
    archive = os.path.join(CACHE, "icon-package.zip")
    if not os.path.exists(archive):
        print(f"Downloading AWS Architecture Icons ({ICON_RELEASE})...", file=sys.stderr)
        urllib.request.urlretrieve(ICON_URL, archive)
    with open(archive, "rb") as f:
        digest = hashlib.sha256(f.read()).hexdigest()
    if digest != ICON_SHA256:
        os.remove(archive)
        sys.exit(f"AWS icon package checksum mismatch ({digest}); not using it.")
    with zipfile.ZipFile(archive) as z:
        for key, member in ICONS.items():
            with z.open(member) as src, open(paths[key], "wb") as dst:
                dst.write(src.read())
    return paths


I = fetch_icons()


def node(key, label):
    return Custom(label, I[key])


def group(key, text):
    """AWS group label: the official group icon at top-left, then the text (Graphviz HTML-like label)."""
    text = text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\n", "<BR ALIGN='LEFT'/>")
    return (
        f"<<TABLE BORDER='0' CELLBORDER='0' CELLSPACING='0' CELLPADDING='2'><TR>"
        f"<TD FIXEDSIZE='TRUE' WIDTH='24' HEIGHT='24'><IMG SRC='{I[key]}' SCALE='TRUE'/></TD>"
        f"<TD WIDTH='6'></TD><TD ALIGN='LEFT' BALIGN='LEFT'>{text}</TD></TR></TABLE>>"
    )


# ---- Styles (AWS group colours from the icon package guidance) ------------------------------------------------
GRAPH = {
    "fontsize": "20",
    "fontname": "Helvetica",
    "pad": "0.5",
    "nodesep": "0.35",
    "ranksep": "0.75",
    "dpi": "96",
    "splines": "spline",
    "labelloc": "t",
}
NODE = {"fontsize": "11", "fontname": "Helvetica"}
BOX = {"labeljust": "l", "fontname": "Helvetica", "margin": "16"}
ACCOUNT = {**BOX, "bgcolor": "#ffffff", "pencolor": "#e7157b", "fontsize": "14"}
REGION = {**BOX, "bgcolor": "#ffffff", "pencolor": "#00a4a6", "fontsize": "13", "style": "dashed"}
VPC = {**BOX, "bgcolor": "#ffffff", "pencolor": "#8c4fff", "fontsize": "12"}
PUBLIC = {**BOX, "bgcolor": "#f2f6e8", "pencolor": "#f2f6e8", "fontsize": "11"}
PRIVATE = {**BOX, "bgcolor": "#e6f6f7", "pencolor": "#e6f6f7", "fontsize": "11"}
SHARED = {**BOX, "bgcolor": "#fafafa", "pencolor": "#7d8998", "fontsize": "12", "style": "dashed"}
REDHAT = {**BOX, "bgcolor": "#fdf1f0", "pencolor": "#ee0000", "fontsize": "14"}
WORKSTATION = {**BOX, "bgcolor": "#fafafa", "pencolor": "#7d8998", "fontsize": "13"}
GREY = {**BOX, "bgcolor": "#f3f3f3", "pencolor": "#aaaaaa", "fontsize": "11", "style": "dashed", "fontcolor": "#555555"}

PRIVATELINK = {"color": "#ee0000", "penwidth": "1.6"}
TRAFFIC = {"color": "#7d8998", "style": "dotted"}
PROVISION = {"color": "#232f3e", "penwidth": "1.4"}
USERS_EDGE = {"color": "#147eba", "penwidth": "1.4"}


def environment(name, purpose, cidrs, pools):
    """One environment's VPC (stack 020) and cluster workers (stack 500). Returns (endpoint, ingress NLB)."""
    vpc_cidr, private_cidr, public_cidr = cidrs
    with Cluster(group("g_vpc", f"idp-{name}  {vpc_cidr}\n{purpose}"), graph_attr=VPC):
        with Cluster(group("g_private", f"private {private_cidr}"), graph_attr=PRIVATE):
            endpoint = node("endpoint", "VPC endpoint to\nhosted control plane")
            workers = [node("asg" if scales else "ec2", label) for label, scales in pools]
        with Cluster(group("g_public", f"public {public_cidr}"), graph_attr=PUBLIC):
            nlb = node("nlb", "ingress NLB")
            nat = node("nat", "NAT gateway")
        endpoint >> Edge(style="invis") >> workers[0]
        workers[0] << Edge(**TRAFFIC) << nlb  # ingress: NLB -> workers (workers drawn above)
        workers[-1] >> Edge(**TRAFFIC) >> nat  # egress: workers -> NAT
    return endpoint, nlb


with Diagram(
    "idp-rosa target state: ROSA HCP on AWS (eu-west-2)",
    filename=OUT,
    outformat="png",
    show=False,
    direction="TB",
    graph_attr=GRAPH,
    node_attr=NODE,
):
    with Cluster("Engineer workstation (macOS, Linux or Windows/WSL2)", graph_attr=WORKSTATION):
        engineer = node("user", "platform engineer\nmake + scripts/tf.sh")
        terraform = Terraform("Terraform\naws + rhcs providers")
        engineer >> Edge(**PROVISION) >> terraform

    with Cluster("Red Hat (outside our AWS account)", graph_attr=REDHAT):
        ocm = RedHat("OpenShift Cluster Manager\n+ managed OIDC config")
        control_planes = node("rosa", "ROSA hosted control planes\n(one per cluster, multi-AZ)")
        ocm >> Edge(**PROVISION) >> control_planes

    with Cluster(group("g_account", "AWS account (Control Tower member)"), graph_attr=ACCOUNT):
        with Cluster("account-wide: stacks 00, 10 and 30", graph_attr=SHARED):
            roles = node("role", "account roles idp-HCP-ROSA-*\noperator roles idp-<env>-*")
            state = node("bucket", "Terraform state\n+ access-log buckets")
            budget = node("budgets", "AWS Budget\nalerts 50/80/100%")
            secrets = node("secrets", "admin password\n(one per cluster)")
            roles >> Edge(style="invis") >> budget
            state >> Edge(style="invis") >> secrets

        with Cluster(group("g_region", "eu-west-2 (London): single AZ eu-west-2a, one NAT gateway per VPC"), graph_attr=REGION):
            plat_ep, plat_nlb = environment(
                "platform",
                "IDP platform: Developer Hub, Argo CD,\nPipelines (24x7, to confirm)",
                ("10.64.0.0/20", "10.64.0.0/22", "10.64.12.0/24"),
                [("default pool\n2 x m6a.xlarge", False), ("ci pool\nm6a.xlarge, 0-2", True)],
            )
            work_ep, _ = environment(
                "workloads",
                "non-prod workloads\n(24x7, to confirm)",
                ("10.65.0.0/20", "10.65.0.0/22", "10.65.12.0/24"),
                [("default pool\n2 x m6a.xlarge", False), ("apps pool\nm6a.xlarge, 0-3", True)],
            )
            sand_ep, _ = environment(
                "sandbox",
                "sandbox: built and\ndestroyed daily",
                ("10.67.0.0/20", "10.67.0.0/22", "10.67.12.0/24"),
                [("default pool\n2 x m6a.xlarge", False)],
            )
            with Cluster("not in a cluster VPC", graph_attr=GREY):
                flowlogs = node("flowlogs", "VPC flow logs (all VPCs)\nCloudWatch, 7 days")
                tgw = node("tgw", "future: Transit Gateway\n10.64.240.0/20")
                demo = node("rosa", "rosa-demo1, never touched\nrosa-vpc 10.0.0.0/16")
                flowlogs >> Edge(style="invis") >> tgw >> Edge(style="invis") >> demo

    developers = node("users", "developers")

    # Provisioning: Terraform drives Red Hat (cluster API) and AWS (state, IAM, network)
    terraform >> Edge(label="RHCS service account", constraint="false", **PROVISION) >> ocm
    terraform >> Edge(label="AWS provider", **PROVISION) >> roles

    # Each hosted control plane reaches its workers through a VPC endpoint (AWS PrivateLink)
    for ep in (plat_ep, work_ep, sand_ep):
        control_planes >> Edge(**PRIVATELINK) >> ep

    # Developers reach the platform's Developer Hub through its ingress load balancer
    plat_nlb << Edge(label="Developer Hub", **USERS_EDGE) << developers
