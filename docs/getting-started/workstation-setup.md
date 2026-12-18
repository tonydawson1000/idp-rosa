# Workstation setup (macOS, Linux, Windows)

<!-- markdownlint-disable MD046 -- MkDocs content tabs indent fenced blocks -->

Everything in this repo runs from a **bash** shell through `make` and `scripts/*.sh`. This page is the one place
that describes workstation setup for every IDP repository: the `idp-gitops` and `idp-team-*-requests` repositories
point here rather than repeating it. The supported workstations are:

| Platform | How | Notes |
|---|---|---|
| **macOS** (Apple silicon or Intel) | Native, with [Homebrew](https://brew.sh) | |
| **Linux** (x86_64 or arm64) | Native | Commands below cover Debian/Ubuntu and Fedora/RHEL |
| **Windows 10/11** | **WSL2**, then follow the Linux steps for its distribution | Ubuntu is the reference; Fedora works with the Fedora/RHEL steps. Native PowerShell/cmd is not supported ([ADR-0013](../adr/0013-workstation-platform-support.md)) |

Every command block in these docs is bash. On Windows, run them **inside the WSL terminal**, not in PowerShell.

Work through the page in order: tools, then [git identity and signing](#all-platforms-git-identity), then
[logging in](#logging-in). [Common setup problems](#common-setup-problems) at the end lists the errors a fresh
machine usually hits.

## Tools

| Tool | Purpose | Version |
|---|---|---|
| git, make, awk, curl, unzip, jq | Basics used by the Makefile, scripts and runbooks | any recent |
| Terraform | Everything | exactly as in `.terraform-version` |
| AWS CLI v2 | AWS access, quota checks | latest |
| Azure CLI (`az`) | Azure sign-in for `gitops-up`, `sandbox-up` and `cost-check` ([ADR-0025](../adr/0025-azure-resource-groups-through-crossplane-with-workload-identity.md)) | latest |
| `rosa` | Account linking, verification, break-glass | latest |
| `oc` | Cluster access | latest |
| pre-commit, tflint, terraform-docs, trivy | Quality gates (`make lint`, `make docs`) | latest |
| MkDocs + techdocs-core | Docs site (`make docs`) | as in `docs/requirements.txt` |
| git-cliff | Changelog (`make changelog`) | 2.14.2 (matches CI) |
| Git host CLI (optional) | Opening PRs, `make git-host-settings` ([below](#git-host-cli-and-signing-key)) | latest |

Python command-line tools (pre-commit, git-cliff, MkDocs) are installed with **pipx** on every platform, so each
gets its own environment and the same version everywhere. Everything else comes from the platform's package
manager or the vendor's release.

If you only work in `idp-gitops` or a team requests repository, you need the basics, pre-commit, git-cliff,
[git identity and signing](#all-platforms-git-identity) and, optionally, the git host CLI. Terraform, `rosa`, `oc`
and the clouds' CLIs are for running the platform.

---

## Windows: set up WSL2 first

1. In an **administrator PowerShell**:

    ```powershell
    wsl --install -d Ubuntu
    ```

    Reboot when prompted, open the distribution from the Start menu, and create your Linux user.
    For Fedora, `wsl --list --online` shows the distribution's current name.

2. Clone the repos **inside the Linux filesystem** (for example `~/src/idp-rosa`), **not** under `/mnt/c/...`.
   That avoids slow file access and Windows line endings in shell scripts.
3. Optional: VS Code with the *WSL* extension (`code .` from the WSL terminal) edits files in WSL directly.
4. Continue with the **Linux** steps below, inside WSL, using the tab for your distribution.

Browser sign-ins work differently in WSL. See [Logging in](#logging-in).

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

# AWS, Azure, ROSA, OpenShift
brew install awscli azure-cli rosa-cli openshift-cli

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
    sudo apt-get install -y git make gawk curl unzip jq python3 pipx
    pipx ensurepath && exec "$SHELL" -l
    ```

=== "Fedora / RHEL / WSL"

    ```bash
    # gawk: minimal images have no awk, and `make help` needs it.
    # libatomic: the Node.js runtime that pre-commit downloads for markdownlint needs it.
    sudo dnf install -y git make gawk libatomic curl unzip jq python3 pipx
    pipx ensurepath && exec "$SHELL" -l
    ```

`pipx ensurepath` adds `~/.local/bin` to your `PATH`; the `exec` starts a new login shell so it takes effect.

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

### 5. Azure CLI

Follow Microsoft's [install guide for Linux](https://learn.microsoft.com/cli/azure/install-azure-cli-linux),
choosing the tab for your distribution (the guide adds Microsoft's package repository). Check with `az version`.

### 6. rosa and oc

```bash
# rosa (upstream release: rosa-linux.tar.gz = x86_64, rosa-linux-arm64.tar.gz = arm64)
ROSA_ASSET=$([ "$ARCH" = arm64 ] && echo rosa-linux-arm64.tar.gz || echo rosa-linux.tar.gz)
curl -sSL "https://github.com/openshift/rosa/releases/latest/download/${ROSA_ASSET}" | tar -xz -C ~/.local/bin rosa

# oc (OpenShift mirror)
OC_ASSET=$([ "$ARCH" = arm64 ] && echo openshift-client-linux-arm64.tar.gz || echo openshift-client-linux.tar.gz)
curl -sSL "https://mirror.openshift.com/pub/openshift-v4/clients/ocp/stable/${OC_ASSET}" | tar -xz -C ~/.local/bin oc
```

### 7. Quality gates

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

Install pre-commit with pipx, not the distribution's package: the git hooks record the Python they were installed
with, and mixing the two breaks them (see [Common setup problems](#common-setup-problems)).

!!! note "Piping installers into a shell"
    The tflint and trivy commands run the vendors' official install scripts. If your organisation doesn't allow
    `curl | sh`, download the release archive from the project's releases page and check its checksum instead.

---

## All platforms: docs, changelog and git hooks

```bash
pipx install mkdocs && pipx inject mkdocs -r docs/requirements.txt
pipx install git-cliff==2.14.2
```

Then, **in each IDP repository you clone** (this one, `idp-gitops`, team requests repositories), from its root:

```bash
make hooks                  # installs the pre-commit AND commit-msg hooks
make lint                   # first run builds every hook's environment; all should pass
```

Run `make hooks` again in each repository whenever you reinstall, upgrade or move pre-commit.

## All platforms: git identity

Commits carry your name and email. The IDP repositories are readable by anyone, so use the **private no-reply
address your git host gives you** (see [below](#git-host-cli-and-signing-key)), not a personal or work email:

```bash
git config --global user.name "<your name>"
git config --global user.email "<your git host no-reply address>"
```

Set the identity before signing: the signature check below uses `user.email`.

## All platforms: signed commits (SSH)

Commits must be signed ([ADR-0018](../adr/0018-git-host-neutral-workflow.md)). `main` rejects a pull request
that contains an unsigned commit, so set this up **before your first commit** on a new machine. SSH signing reuses
an SSH key, so you don't need GPG. This part is the same on every git host:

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
# One line: your email, then the public key. Rewritten, not appended, so it's safe to run again; tr removes any
# Windows line ending (a key copied through Windows tools breaks the file with "invalid key^M").
printf '%s %s\n' "$(git config user.email)" "$(tr -d '\r' < ~/.ssh/id_ed25519_signing.pub)" > ~/.config/git/allowed_signers
git config --global gpg.ssh.allowedSignersFile ~/.config/git/allowed_signers
git log --show-signature -1     # after your next commit: "Good \"git\" signature"
```

Then register the public key with the git host as a **signing** key ([next section](#git-host-cli-and-signing-key)).
Each machine you commit from needs this once.

## Git host CLI and signing key

This is the only page section that depends on which git host holds the repository
([ADR-0018](../adr/0018-git-host-neutral-workflow.md)). Everything else in these docs works with any host.

**What you need from the host, whichever it is:**

1. Your private no-reply commit email, for [git identity](#all-platforms-git-identity).
2. Your SSH **public** signing key (`~/.ssh/id_ed25519_signing.pub`) registered in your profile as a *signing*
   key, if the host verifies signatures.
3. Optionally, the host's CLI, logged in, for opening pull requests from the terminal and for `make git-host-settings`.

**Current host: GitHub.**

- **No-reply email:** Settings → Emails → *Keep my email addresses private* shows it
  (`<id>+<username>@users.noreply.github.com`).
- **Signing key, in the web UI** (no CLI needed): Settings → SSH and GPG keys → New SSH key, **Key type: Signing
  Key**, and paste the contents of `~/.ssh/id_ed25519_signing.pub`.
- **CLI:** `brew install gh` on macOS; `sudo dnf install gh` on Fedora; on Debian/Ubuntu, the
  [official Linux packages](https://github.com/cli/cli/blob/trunk/docs/install_linux.md).

Log the CLI in, then (if you didn't use the web UI) add the signing key with it:

=== "macOS / Linux desktop"

    ```bash
    gh auth login --hostname github.com --git-protocol https --web
    ```

=== "WSL, SSH sessions, containers"

    ```bash
    gh auth login --hostname github.com --git-protocol https --web
    ```

    It prints a one-time code. If no browser opens, open <https://github.com/login/device> in your Windows browser
    yourself and enter the code. If that page fails, log in
    with a token instead: create a classic personal access token with the `repo`, `read:org` and
    `admin:ssh_signing_key` scopes, save it to a file only you can read, and run
    `gh auth login --hostname github.com --with-token < <token file>`, then delete the file.

```bash
gh auth refresh -h github.com -s admin:ssh_signing_key
gh ssh-key add ~/.ssh/id_ed25519_signing.pub --type signing --title "$(hostname) signing"
```

Signed commits show as **Verified** there, and squash merges made in its web UI are signed by the host.

When opening a pull request with the CLI, give the title explicitly (`gh pr create --title "<type>(<scope>): ..."`).
`--fill` and the web form default to the branch name when a pull request has more than one commit, and the
**PR title** and **Changelog** checks then fail.

When the repository moves host, replace this section (and the adapter files listed in ADR-0018), nothing else.

## Verify

```bash
for t in git make awk jq terraform aws az rosa oc tflint terraform-docs trivy pre-commit mkdocs git-cliff; do
  printf '%-15s' "$t"; command -v "$t" >/dev/null && echo ok || echo MISSING
done
terraform version                       # must match .terraform-version
git config user.email                   # your no-reply address
git config commit.gpgsign               # true
make help                               # lists the targets (needs awk)
make validate                           # no credentials needed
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
    ARM_SUBSCRIPTION_ID=<subscription id>
    ```

    `AWS_REGION` is for the `rosa` CLI; Terraform takes its region from `config/account.yaml`.
    `ARM_SUBSCRIPTION_ID` is the Azure subscription ([Crossplane Azure up](../runbooks/crossplane-azure-up.md)).

2. Load it into each new shell (a new terminal tab or window starts without it):

    ```bash
    set -a; . ~/.config/idp-rosa/env; set +a
    ```

    `set -a` exports every variable the file sets, so `terraform`, `aws`, `az` and `rosa` all see them. Nothing is
    printed. "Permission denied" means the file's owner or mode is wrong: `ls -l ~/.config/idp-rosa/env` should show
    you as the owner and `-rw-------`.

3. Sign in to AWS and Azure. The sign-ins expire (typically within a day), so do this at the start of each day:

| Sign-in | macOS / Linux desktop | WSL, SSH sessions, containers |
|---|---|---|
| AWS IAM Identity Center (SSO) | `aws sso login` | `aws sso login --use-device-code` |
| Azure | `az login` | `az login --use-device-code` |

The device-code forms print a URL and a code to open in any browser, for example the Windows browser when you are
in WSL. `make sandbox-up` signs in for you with the browser forms when a session has expired; in WSL, sign in with
the device-code forms first and it skips that step.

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

## Common setup problems

| Symptom | Cause | Fix |
|---|---|---|
| `make: command not found` | Minimal image without make | Install the [basics](#1-basics-and-pipx) |
| `make help`: `awk: No such file or directory` | Minimal Fedora image has no awk | `sudo dnf install gawk` |
| `make hooks`: `pre-commit: No such file or directory` | pre-commit not installed, or `~/.local/bin` not on `PATH` | `pipx install pre-commit`; `pipx ensurepath` and open a new shell |
| A hook fails with `libatomic.so.1: cannot open shared object file` | The Node.js runtime pre-commit downloads needs libatomic | `sudo dnf install libatomic` (Debian/Ubuntu: `libatomic1`), then `make lint` |
| A commit fails with `No module named pre_commit` | The hooks point at a pre-commit that was removed or moved (for example dnf → pipx) | `make hooks` again in each repository |
| `make changelog`: `git-cliff` not found | Not in the distribution's repositories | `pipx install git-cliff==2.14.2` |
| The git host CLI's browser login fails from WSL | WSL can't hand the login to a browser | Use the device-code or token login in [Git host CLI and signing key](#git-host-cli-and-signing-key) |
| `git log --show-signature`: `allowed_signers:1: invalid key^M` and `No principal matched` | Windows line ending in `~/.config/git/allowed_signers` (the signature itself is good; only the local check fails) | Rebuild the file with the `printf` line in [signed commits](#all-platforms-signed-commits-ssh); if `grep -c $'\r' ~/.ssh/id_ed25519_signing.pub` is above 0, strip the key file too: `tr -d '\r' < ~/.ssh/id_ed25519_signing.pub > /tmp/k && mv /tmp/k ~/.ssh/id_ed25519_signing.pub` |
| Argo CD shows the app **OutOfSync** with `Unsupported value: ""` on `managementPolicies` | The `*` in `managementPolicies: ["*"]` was lost when the YAML was copied (some terminals treat `*` as formatting) | Fix the file to `["*"]` in a new pull request; copy YAML from the file in the repository, not from rendered text |
| The **PR title** and **Changelog** checks fail | The pull request is titled with the branch name | Edit the title to the Conventional Commit form; both checks run again |
| Checks pass but the pull request can't be merged; commits show as unsigned | Commits made before [signing](#all-platforms-signed-commits-ssh) was set up | Set up signing, then make a new branch from `main`, redo the change (copy the files across), push and open a new pull request; close the old one. Don't rewrite and force-push the old branch |
