# Workstation setup (macOS, Linux, Windows)

<!-- markdownlint-disable MD046 -- MkDocs content tabs indent fenced blocks -->

Everything in this repo runs from a **bash** shell through `make` and `scripts/*.sh`. The supported
workstations are:

| Platform | How | Notes |
|---|---|---|
| **macOS** (Apple silicon or Intel) | Native, with [Homebrew](https://brew.sh) | |
| **Linux** (x86_64 or arm64) | Native | Commands below cover Debian/Ubuntu and Fedora/RHEL |
| **Windows 10/11** | **WSL2 + Ubuntu**, then follow the Linux steps | Native PowerShell/cmd is not supported ([ADR-0013](../adr/0013-workstation-platform-support.md)) |

Every command block in these docs is bash. On Windows, run them **inside the WSL Ubuntu terminal**,
not in PowerShell.

## Tools

| Tool | Purpose | Version |
|---|---|---|
| git, make, curl, unzip, jq | Basics used by the Makefile, scripts and runbooks | any recent |
| Terraform | Everything | exactly as in `.terraform-version` |
| AWS CLI v2 | AWS access, quota checks | latest |
| `rosa` | Account linking, verification, break-glass | latest |
| `oc` | Cluster access | latest |
| pre-commit, tflint, terraform-docs, trivy | Quality gates (`make lint`, `make docs`) | latest |
| MkDocs + techdocs-core | Docs site (`make docs`) | as in `docs/requirements.txt` |
| git-cliff | Changelog (`make changelog`) | 2.14.2 (matches CI) |
| Git host CLI (optional) | Opening PRs, `make git-host-settings` ([below](#git-host-cli-and-signing-key)) | latest |

---

## Windows: set up WSL2 first

1. In an **administrator PowerShell**:

    ```powershell
    wsl --install -d Ubuntu
    ```

    Reboot when prompted, open **Ubuntu** from the Start menu, and create your Linux user.

2. Clone the repo **inside the Linux filesystem** (for example `~/src/idp-rosa`), **not** under `/mnt/c/...`.
   That avoids slow file access and Windows line endings in shell scripts.
3. Optional: VS Code with the *WSL* extension (`code .` from the Ubuntu terminal) edits files in WSL directly.
4. Continue with the **Linux (Debian/Ubuntu)** steps below, inside Ubuntu.

Browser logins work differently in WSL. See [Logging in](#logging-in).

---

## macOS

```bash
# Basics (git and make come with the Xcode command line tools)
xcode-select --install 2>/dev/null || true
brew install jq pipx
pipx ensurepath

# Terraform at the version pinned in .terraform-version
brew install tfenv
tfenv install && tfenv use      # run from the repo root

# AWS, ROSA, OpenShift
brew install awscli rosa-cli openshift-cli

# Quality gates
brew install --cask terraform-linters/tap/tflint
brew install terraform-docs trivy
pipx install pre-commit
```

---

## Linux

### 1. Basics and pipx

=== "Debian / Ubuntu / WSL"

    ```bash
    sudo apt-get update
    sudo apt-get install -y git make curl unzip jq python3 pipx
    pipx ensurepath && exec "$SHELL" -l
    ```

=== "Fedora / RHEL"

    ```bash
    sudo dnf install -y git make curl unzip jq python3 pipx
    pipx ensurepath && exec "$SHELL" -l
    ```

### 2. Architecture helper

The downloads below differ for x86_64 and arm64. Set this once per shell:

```bash
case "$(uname -m)" in
  x86_64)        ARCH=amd64; AWSARCH=x86_64 ;;
  aarch64|arm64) ARCH=arm64; AWSARCH=aarch64 ;;
esac
mkdir -p ~/.local/bin   # on PATH after `pipx ensurepath`
```

### 3. Terraform (pinned via tfenv)

```bash
git clone --depth=1 https://github.com/tfutils/tfenv.git ~/.tfenv
ln -sf ~/.tfenv/bin/* ~/.local/bin/
tfenv install && tfenv use      # run from the repo root; reads .terraform-version
```

### 4. AWS CLI v2

```bash
curl -sSLo /tmp/awscliv2.zip "https://awscli.amazonaws.com/awscli-exe-linux-${AWSARCH}.zip"
unzip -q /tmp/awscliv2.zip -d /tmp && sudo /tmp/aws/install --update
```

### 5. rosa and oc

```bash
# rosa (upstream release: rosa-linux.tar.gz = x86_64, rosa-linux-arm64.tar.gz = arm64)
ROSA_ASSET=$([ "$ARCH" = arm64 ] && echo rosa-linux-arm64.tar.gz || echo rosa-linux.tar.gz)
curl -sSL "https://github.com/openshift/rosa/releases/latest/download/${ROSA_ASSET}" | tar -xz -C ~/.local/bin rosa

# oc (OpenShift mirror)
OC_ASSET=$([ "$ARCH" = arm64 ] && echo openshift-client-linux-arm64.tar.gz || echo openshift-client-linux.tar.gz)
curl -sSL "https://mirror.openshift.com/pub/openshift-v4/clients/ocp/stable/${OC_ASSET}" | tar -xz -C ~/.local/bin oc
```

### 6. Quality gates

```bash
# tflint (official installer)
curl -sSL https://raw.githubusercontent.com/terraform-linters/tflint/master/install_linux.sh | bash

# terraform-docs (check https://github.com/terraform-docs/terraform-docs/releases for the latest version)
TFDOCS_VERSION=v0.25.1
curl -sSL "https://github.com/terraform-docs/terraform-docs/releases/download/${TFDOCS_VERSION}/terraform-docs-${TFDOCS_VERSION}-linux-${ARCH}.tar.gz" |
  tar -xz -C ~/.local/bin terraform-docs

# trivy (official installer)
curl -sSfL https://raw.githubusercontent.com/aquasecurity/trivy/main/contrib/install.sh | sh -s -- -b ~/.local/bin

pipx install pre-commit
```

!!! note "Piping installers into a shell"
    The tflint and trivy commands run the vendors' official install scripts. If your organisation doesn't allow
    `curl | sh`, download the release archive from the project's releases page and check its checksum instead.

---

## All platforms: docs, changelog and git hooks

```bash
pipx install mkdocs && pipx inject mkdocs -r docs/requirements.txt
pipx install git-cliff==2.14.2
make hooks                  # run from the repo root: installs pre-commit AND commit-msg hooks
```

## All platforms: signed commits (SSH)

Commits must be signed ([ADR-0018](../adr/0018-git-host-neutral-workflow.md)). SSH signing reuses an SSH key,
so you don't need GPG. This part is the same on every git host:

```bash
ssh-keygen -t ed25519 -C "git-signing" -f ~/.ssh/id_ed25519_signing    # skip if you already have a signing key
git config --global gpg.format ssh
git config --global user.signingkey ~/.ssh/id_ed25519_signing.pub
git config --global commit.gpgsign true
git config --global tag.gpgsign true
```

Verify signatures locally:

```bash
mkdir -p ~/.config/git
echo "$(git config user.email) $(cat ~/.ssh/id_ed25519_signing.pub)" >> ~/.config/git/allowed_signers
git config --global gpg.ssh.allowedSignersFile ~/.config/git/allowed_signers
git log --show-signature -1
```

## Git host CLI and signing key

This is the only page section that depends on which git host holds the repository
([ADR-0018](../adr/0018-git-host-neutral-workflow.md)). Everything else in these docs works with any host.

**What you need from the host, whichever it is:**

1. Your SSH **public** signing key (`~/.ssh/id_ed25519_signing.pub`) registered in your profile as a *signing*
   key, if the host verifies signatures.
2. Optionally, the host's CLI, logged in, for opening pull requests from the terminal and for `make git-host-settings`.

**Current host: GitHub.** Install the CLI with `brew install gh` on macOS, or from the
[official Linux packages](https://github.com/cli/cli/blob/trunk/docs/install_linux.md) on Linux and WSL2. Then:

```bash
gh auth login
gh auth refresh -h github.com -s admin:ssh_signing_key
gh ssh-key add ~/.ssh/id_ed25519_signing.pub --type signing --title "$(hostname) signing"
```

Signed commits show as **Verified** there, and squash merges made in its web UI are signed by the host.

When the repository moves host, replace this section (and the adapter files listed in ADR-0018), nothing else.

## Verify

```bash
for t in git make jq terraform aws rosa oc tflint terraform-docs trivy pre-commit mkdocs git-cliff; do
  printf '%-15s' "$t"; command -v "$t" >/dev/null && echo ok || echo MISSING
done
terraform version           # must match .terraform-version
make validate               # no credentials needed
```

## Logging in

Credentials and private values come from environment variables, the same on every platform. Keep them in one
private file outside the repo, and load it into every new shell before running `make`.

1. Create the file once, as yourself (not with `sudo`: a root-owned file with mode 600 is unreadable to you):

    ```bash
    mkdir -p ~/.config/idp-rosa
    touch ~/.config/idp-rosa/env
    chmod 600 ~/.config/idp-rosa/env
    ```

    Then open it in your editor and add these lines (don't paste secrets into the terminal, where they land in
    shell history):

    ```bash
    AWS_PROFILE=<profile>
    AWS_REGION=eu-west-2
    RHCS_CLIENT_ID=<id>
    RHCS_CLIENT_SECRET=<secret>
    TF_VAR_budget_alert_emails='["<team mailbox>"]'
    ```

    `AWS_REGION` is for the `rosa` CLI; Terraform takes its region from `config/account.yaml`.

2. Load it into each new shell (a new terminal tab or window starts without it):

    ```bash
    set -a; . ~/.config/idp-rosa/env; set +a
    ```

    `set -a` exports every variable the file sets, so `terraform`, `aws` and `rosa` all see them. Nothing is printed.
    "Permission denied" means the file's owner or mode is wrong: `ls -l ~/.config/idp-rosa/env` should show you as
    the owner and `-rw-------`.

3. Log in to AWS. The login expires (typically within a day), so do this at the start of each day:

| Login | macOS / Linux desktop | WSL, SSH sessions, containers |
|---|---|---|
| AWS IAM Identity Center (SSO) | `aws sso login` | `aws sso login --use-device-code` |

The daily routine needs no Red Hat login. `make preflight` and `make cost-check` run `rosa` as the Red Hat service
account from the env file (`RHCS_CLIENT_ID` / `RHCS_CLIENT_SECRET`, the same one Terraform uses), with their own
login saved in `~/.config/idp-rosa/ocm.json`. They never use or replace your personal `rosa` login.

Log in to Red Hat as yourself only when you run `rosa` commands by hand, for example the account linking in
[AWS account prerequisites](aws-account-prerequisites.md) or the troubleshooting runbooks. Your commands then run
as you, and Red Hat's audit log names you rather than the service account:

| Login | macOS / Linux desktop | WSL, SSH sessions, containers |
|---|---|---|
| Red Hat (`rosa`), only for commands you run by hand | `rosa login --use-auth-code` (opens a browser) | `rosa login --use-device-code` (prints a URL and code to open in any browser) |

After you rotate the service account's secret, delete `~/.config/idp-rosa/ocm.json`. The scripts log in again with
the new secret.

`make preflight` checks the AWS login, the service-account login and the variables above.

!!! tip "Keep secrets out of shell history"
    The env file lives outside the repo, so it can't be committed. If you'd rather not keep the secret on disk,
    load `RHCS_CLIENT_SECRET` from your password manager's CLI in the same way.
