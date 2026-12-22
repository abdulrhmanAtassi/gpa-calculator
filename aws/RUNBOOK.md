# Session 3 runbook: the GPA Calculator pipeline on AWS

GitHub → CodePipeline → CodeBuild → Amazon ECR → EC2 (deployed with Systems Manager, no SSH keys).

This adds an AWS version next to the GitHub Actions version. It reuses the same
app, tests and `deploy.sh`. New files:

```text
buildspec.yml                 Written live with the students (CodeBuild: lint, test, build, push, deploy)
buildspec.example.yml         The finished version, for anyone who gets stuck
Dockerfile                    Same as before, but the base image comes from ECR Public
aws/deploy-ssm.sh             Runs in CodeBuild: sends deploy.sh to EC2 through Systems Manager
aws/ec2-user-data.sh          EC2 startup script: installs Docker and Nginx
aws/codebuild-extra-policy.json   Extra permissions for the CodeBuild role
aws/RUNBOOK.md                This file
```

Pick **one Region** and use it for everything (the slides say `[eu-central-1]`).
Write these down as you go:

| Value | Example | Where you get it |
|-------|---------|------------------|
| Account ID | `123456789012` | Top-right menu in the console |
| Region | `eu-central-1` | Top-right menu in the console |
| ECR URI | `123456789012.dkr.ecr.eu-central-1.amazonaws.com/gpa-calculator` | Step 3 |
| Instance ID | `i-0abc123def4567890` | Step 4 |

---

## 0. The repository

1. Fork `github.com/Ahmad-thiab/gpa-calculator` to your GitHub account.
2. Upload `buildspec.example.yml`, `Dockerfile` (replace the old one) and the `aws`
   folder to your fork. Students then fork **your** fork, so they get these files too.
3. Leave GitHub Actions **disabled** in the fork (GitHub's default for forks), so
   only AWS runs the pipeline.

## 1. Account basics (Part 1 of the session)

- Root user: turn on MFA. Then create an IAM user with `AdministratorAccess`,
  add MFA to it, and sign in with it. Stop using root.
- Billing → Budgets → Create budget → **Zero spend budget** → your email.
- Choose the Region in the top-right menu.

## 2. The EC2 role

IAM → Roles → Create role

- Trusted entity: **AWS service → EC2**
- Policies: `AmazonSSMManagedInstanceCore` and `AmazonEC2ContainerRegistryReadOnly`
- Name: `gpa-ec2-role`

## 3. The registry

ECR → Private registry → Create repository

- Name: `gpa-calculator` (everything else default)
- Copy the **URI**.

## 4. The server

EC2 → Launch instance

| Setting | Value |
|---------|-------|
| Name | `gpa-server` |
| Image | Amazon Linux 2023 (x86_64) |
| Instance type | `t3.micro` |
| Key pair | **Proceed without a key pair** |
| Network | Security group: **allow HTTP (80) from anywhere**. Untick SSH. |
| Advanced details → IAM instance profile | `gpa-ec2-role` |
| Advanced details → User data | contents of `aws/ec2-user-data.sh` |

Launch, then copy the **Instance ID** and **Public IPv4 address**.

Check after 2–3 minutes:

- Systems Manager → Fleet Manager lists the instance as **Online**.
- `http://PUBLIC_IP` shows **502 Bad Gateway**. That's correct: Nginx is running,
  nothing is deployed yet. Use `http://`, not `https://`.

## 5a. Write buildspec.yml (type it, don't copy it)

In the fork: **Add file → Create new file**, name it `buildspec.yml`, at the top level.

```yaml
version: 0.2
phases:
  install:
    runtime-versions:
      python: 3.11
    commands:
      - pip install -r requirements.txt
  pre_build:
    commands:
      - flake8 app.py web.py test_app.py
      - pytest
  build:
    commands:
      - TAG=$CODEBUILD_RESOLVED_SOURCE_VERSION
      - aws ecr get-login-password |
        docker login -u AWS --password-stdin ${REPO%%/*}
      - docker build -t $REPO:$TAG .
      - docker push $REPO:$TAG
      - bash aws/deploy-ssm.sh $TAG
```

- Spaces only, no tabs. Each level is two spaces.
- The ECR login is one command on two lines. The second line has no dash.
- Commit to `main`. Do this **before** creating the pipeline.

## 5b. The pipeline (and the build project inside it)

CodePipeline → Create pipeline → **Build custom pipeline**

1. **Settings:** name `gpa-pipeline`, new service role (defaults).
2. **Source:** GitHub (via GitHub App) → **Connect to GitHub** → name it → install
   the app on your account → choose your fork → branch `main`. Wait until the
   connection shows **Available**. Trigger: push to `main` (default).
3. **Build:** AWS CodeBuild → **Create project**. In the pop-up:

   | Setting | Value |
   |---------|-------|
   | Project name | `gpa-build` |
   | Environment | Managed image · EC2 · Amazon Linux · Standard runtime · latest image |
   | Privileged | **On** (needed to build Docker images) |
   | Service role | New service role (note its name) |
   | Environment variables | `REPO` = your ECR URI · `INSTANCE_ID` = your instance ID |
   | Buildspec | Use a buildspec file (`buildspec.yml`) |
   | Logs | CloudWatch Logs on (default) |

   Back in the wizard, pick `gpa-build`.
4. **Test stage:** skip. **Deploy stage:** skip (our build deploys).
5. Create pipeline. The first run starts by itself.

**The first run fails at `docker login` with `AccessDenied`. That's expected,
and a good teaching moment:** the build is allowed to run, but not yet to push
images or send commands.

6. IAM → Roles → the CodeBuild role from step 3 → Add permissions → Create inline
   policy → JSON → paste `aws/codebuild-extra-policy.json`. Replace `REGION`,
   `ACCOUNT_ID` and `INSTANCE_ID`. Name it `gpa-deploy`.
7. CodePipeline → `gpa-pipeline` → **Release change**.

When both stages are green, open `http://PUBLIC_IP`. The GPA Calculator is live,
with the commit version in the footer. (Checkpoint 3.)

## 6. Break it, fix it (Part 4)

Edit files directly on GitHub (pencil icon → Commit to `main`). Every commit to
`main` runs the pipeline. These come from `FAILURE_SCENARIOS.md`.

| Push | Change | Expected |
|------|--------|----------|
| 1 | `app.py`: add `import os` under the docstring | Build fails in **pre_build** at flake8: `F401 'os' imported but unused`. Nothing pushed or deployed. |
| 2 | Remove the import. Change `"A": 4.0` to `"A": 3.0` | flake8 passes, **pytest** fails: `assert 3.0 == 4.0`. Site keeps the old version. |
| 3 | Change it back to `4.0` | All green. New version in the footer, new tag in ECR. |

Optional, if there's time:

- **Scenario 4** (`Dockerfile` last line `web:app` → `web:application`): the image
  builds, the health check fails on the server, and `deploy.sh` restores the old
  version. The build is red, the site stays up.
- **Scenario 5** (`"A-": 3.7` → `2.7`): everything passes, but the result is wrong.
  Roll back by hand (step 8).

## 7. Where to look

| Where | What you see |
|-------|--------------|
| CodePipeline → execution | Which stage failed |
| CodeBuild → build run → Build logs | The first error line (scroll to the first failure, not the last) |
| CloudWatch → Log groups → `/aws/codebuild/gpa-build` | The same logs, kept afterwards |
| Systems Manager → Run Command → Command history | The output of `deploy.sh` on the server |

## 8. Roll back by hand

1. ECR → `gpa-calculator` → Images: copy the **full tag** (commit SHA) of the last
   good version.
2. Systems Manager → Run Command → Run command → `AWS-RunShellScript`.
3. Targets: choose the instance manually. Commands (replace the three values):

   ```bash
   export HOME=/root
   aws ecr get-login-password --region REGION | docker login --username AWS --password-stdin ACCOUNT_ID.dkr.ecr.REGION.amazonaws.com
   IMAGE=ECR_URI bash /opt/gpa/deploy.sh FULL_SHA
   ```

4. Run, then refresh the site and check the footer.

The rollback doesn't change `main`: the next commit deploys `main` again. Fix
or revert the bug first.

## 9. Clean up (end of session)

1. CodePipeline: delete `gpa-pipeline`.
2. CodeBuild: delete `gpa-build`.
3. EC2: **terminate** `gpa-server`.
4. ECR: delete the `gpa-calculator` repository (and its images).
5. Billing → check that nothing is still running.

Also empty and delete the S3 bucket whose name starts with `codepipeline-`.
CodePipeline created it to hold the source zip, and deleting the pipeline leaves it.

The GitHub connection, the IAM roles and the budget cost nothing and can stay.

## When something goes wrong

| Symptom | Likely cause and fix |
|---------|----------------------|
| `Cannot connect to the Docker daemon` in CodeBuild | Privileged mode is off. Edit the project → Environment → Privileged. |
| `AccessDenied` at `docker login` or `docker push` | The inline policy is missing, or `REGION`/`ACCOUNT_ID` are wrong. |
| `AccessDeniedException ... ssm:SendCommand` | The instance ARN in the policy doesn't match `INSTANCE_ID`. |
| `InvalidInstanceId` | The instance isn't in Fleet Manager: role missing, still starting, or a different Region. If you attached the role after launch, reboot the instance. |
| `Set REPO ...` or `Set INSTANCE_ID ...` | The environment variable is missing on the CodeBuild project. |
| Error about `runtime-versions` | Pick the latest Amazon Linux standard image on the build project. |
| Pipeline doesn't start on push | The GitHub connection is not **Available**, or you pushed to a branch other than `main`. |
| Site shows `502 Bad Gateway` after a green run | The container isn't running. Check the Run Command output. |
| Site doesn't load at all | Port 80 is not open in the security group, or you typed `https://`. |
| `toomanyrequests` from Docker Hub | The fork still has the old `Dockerfile`. Its first line should be `FROM public.ecr.aws/docker/library/python:3.11-slim`. |
| `YAML_FILE_ERROR` | Wrong indentation or a tab in `buildspec.yml`. Compare with `buildspec.example.yml`. |
| `YAML file does not exist` | `buildspec.yml` is missing, misspelled or inside a folder. |
| `refused to connect` on the public IP | Nginx isn't running: the User data was missing or is still running. Wait 3 minutes, then check `/var/log/gpa-setup.log` through EC2 → Connect → Session Manager. |
