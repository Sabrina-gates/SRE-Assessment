# SRE AWS Technical Challenge

Terraform for a small proof-of-concept AWS environment: an Apache web tier in an Auto Scaling group behind an Application Load Balancer, a management (bastion) host, and a VPC split into management, application and backend subnets. Part Two (operational analysis, improvement plan and runbook) is further down.

> **Not deployed.** I didn't have an AWS account for this challenge, so the code was written and validated without being applied. In place of apply logs, [`docs/validation/`](docs/validation/) has the `fmt`, `validate`, `tflint` and `terraform test` output plus the full plan from a mocked provider. See [Evidence](#evidence) for what that does and doesn't prove.

## Contents

- [Solution overview](#solution-overview)
- [Architecture](#architecture)
- [Repository layout](#repository-layout)
- [Deployment](#deployment)
- [Design decisions](#design-decisions)
- [Assumptions](#assumptions)
- [Notes from the challenge](#notes-from-the-challenge)
- [Evidence](#evidence)
- [Part Two: operational analysis](#part-two-operational-analysis)
- [Improvement plan](#improvement-plan)
- [Runbook](#runbook)
- [References](#references)

## Solution overview

| Requirement | How it's met |
|---|---|
| 1 VPC, 10.1.0.0/16 | `module.vpc` (terraform-aws-modules/vpc) |
| 3 subnets (Application, Management, Backend), all /24, across two AZs | One /24 per tier in each of two AZs (6 subnets, see [Assumptions](#assumptions)) |
| Management reachable from the internet | Management subnets route to an internet gateway |
| Other subnets not reachable from the internet | Application subnets are private (outbound only, via NAT). Backend subnets have no internet route at all |
| ASG of Linux EC2 in the application subnet, 2 min / 6 max, t2.micro | `module.web_asg`, Amazon Linux 2023, in the two application subnets |
| ASG security group: SSH from the management EC2, web traffic from the ALB, nothing external | `module.web_sg`: port 22 from the bastion's security group, port 80 from the ALB's security group, no other inbound rules |
| Script the Apache install | [`templates/web_user_data.sh.tftpl`](terraform/templates/web_user_data.sh.tftpl), run as user data |
| 1 Linux EC2 in the management subnet, t2.micro, SSH from one IP or range only | `module.bastion`, SSH allowed only from `admin_cidr` (`0.0.0.0/0` is rejected) |
| SSH from the management EC2 to the ASG | Allowed by the security groups; done with SSH agent forwarding, see [Check it works](#check-it-works) |
| One ALB sending web traffic to the ASG | `module.alb`, HTTP :80 listener forwarding to the ASG's target group |
| Use Terraform modules | terraform-aws-modules: vpc, security-group, ec2-instance, autoscaling, alb, s3-bucket |
| At least 2 implemented improvements | 3: tighter security group egress, CloudWatch alarms, and an S3 log bucket with a bucket policy. See [Improvement plan](#improvement-plan) |

## Architecture

```mermaid
flowchart TB
    users(["Internet users"])
    admin(["Admin (admin_cidr)"])

    subgraph vpc["VPC 10.1.0.0/16, two AZs"]
        igw["Internet gateway"]

        subgraph mgmt["Management subnets (public): 10.1.0.0/24, 10.1.1.0/24"]
            alb["Application Load Balancer<br/>HTTP :80"]
            bastion["Bastion EC2<br/>t2.micro"]
            nat["NAT gateway"]
        end

        subgraph app["Application subnets (private): 10.1.10.0/24, 10.1.11.0/24"]
            asg["Auto Scaling group<br/>2-6 x t2.micro, Apache"]
        end

        subgraph backend["Backend subnets (isolated): 10.1.20.0/24, 10.1.21.0/24"]
            reserved["Reserved, no resources<br/>no internet route"]
        end
    end

    s3[("S3 bucket<br/>ALB access logs")]
    cw["CloudWatch alarms"]
    sns["SNS topic<br/>email alerts"]

    users -- "HTTP 80" --> igw
    admin -- "SSH 22" --> igw
    igw --> alb
    igw --> bastion
    alb -- "HTTP 80" --> asg
    bastion -- "SSH 22" --> asg
    asg -- "HTTPS 443 out" --> nat
    nat --> igw
    alb -. "access logs" .-> s3
    alb -. "target health" .-> cw
    bastion -. "status checks" .-> cw
    cw -. "alarms" .-> sns
```

Each tier has one subnet per AZ:

| Tier | AZ a | AZ b | Route to the internet |
|---|---|---|---|
| Management | 10.1.0.0/24 | 10.1.1.0/24 | Internet gateway (in and out) |
| Application | 10.1.10.0/24 | 10.1.11.0/24 | NAT gateway (out only) |
| Backend | 10.1.20.0/24 | 10.1.21.0/24 | None |

Security group rules:

| Security group | Inbound | Outbound |
|---|---|---|
| ALB | 80 from `0.0.0.0/0` | 80 to the web servers' SG |
| Bastion | 22 from `admin_cidr` | 22 to the web servers' SG, 443 to the internet (OS updates) |
| Web servers | 80 from the ALB's SG, 22 from the bastion's SG | 443 to the internet via NAT (package installs) |

## Repository layout

```
.pre-commit-config.yaml         fmt, validate and tflint on every commit
terraform/
  versions.tf, providers.tf     Terraform and AWS provider versions, default tags
  variables.tf, locals.tf       Inputs, and the values fixed by the challenge (CIDR, t2.micro, 2-6)
  network.tf                    VPC, subnets, NAT gateway, AZ selection
  security_groups.tf            All security groups and rules
  compute.tf                    AMI lookup, key pair, bastion, web Auto Scaling group
  load_balancer.tf              ALB, listener, target group
  logging.tf                    S3 bucket for ALB access logs (improvement)
  monitoring.tf                 SNS topic and CloudWatch alarms (improvement)
  outputs.tf
  templates/web_user_data.sh.tftpl   Apache install script
  tests/requirements.tftest.hcl      Plan-only checks of the requirements
  terraform.tfvars.example
docs/validation/                Check output and the full plan (evidence)
```

## Deployment

### Prerequisites

- Terraform 1.10 or later, and AWS credentials with rights to create VPC, EC2, Auto Scaling, ELB, S3, CloudWatch and SNS resources (for example `aws configure` or `AWS_PROFILE`).
- An SSH key pair. To create one: `ssh-keygen -t ed25519 -f ~/.ssh/sre-challenge`
- Your public IP, for example from `curl https://checkip.amazonaws.com`

### Steps

```bash
git clone https://github.com/Sabrina-gates/SRE-Assessment.git
cd SRE-Assessment/terraform

cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars:
#   admin_cidr     = "<your IP>/32"
#   ssh_public_key = "<contents of ~/.ssh/sre-challenge.pub>"
#   alarm_email    = "<your email>"   (optional)

terraform init
terraform plan -out tfplan
terraform apply tfplan
```

State is kept locally in `terraform/terraform.tfstate`, which is git-ignored. See [Design decisions](#design-decisions).

### Check it works

Give the web servers 3 to 5 minutes to install Apache and pass the ALB health check, then:

```bash
terraform output web_url
curl "$(terraform output -raw web_url)"     # run a few times: the instance ID and AZ should change
```

SSH to the bastion, then on to a web server:

```bash
ssh-add ~/.ssh/sre-challenge
ssh -A ec2-user@"$(terraform output -raw bastion_public_ip)"

# on the bastion
ssh ec2-user@<web server private IP>
```

To list the web servers' private IPs (default names):

```bash
aws ec2 describe-instances \
  --filters "Name=tag:Name,Values=sre-challenge-poc-web" "Name=instance-state-name,Values=running" \
  --query "Reservations[].Instances[].[InstanceId,Placement.AvailabilityZone,PrivateIpAddress]" --output table
```

If you set `alarm_email`, AWS emails a confirmation link. Alerts only arrive after it's accepted.

### Run the tests

```bash
cd terraform
terraform init
terraform test
```

The tests use a mocked AWS provider, so they don't need credentials.

### Tear down

```bash
terraform destroy
```

## Design decisions

| Decision | Why | Trade-off |
|---|---|---|
| Community modules from [terraform-aws-modules](https://registry.terraform.io/namespaces/terraform-aws-modules), pinned to exact versions | The challenge requires modules, and Coalfire's AWS modules weren't publicly available (see [Notes](#notes-from-the-challenge)). These are widely used and maintained | Less control than writing my own modules. Some defaults had to be switched off, such as random name suffixes |
| Values set by the challenge (VPC CIDR, t2.micro, 2-6 hosts) are `locals`, not variables | They're requirements, so a tfvars file shouldn't be able to change them | Less flexible if the code is reused |
| Internet-facing ALB in the management subnets | An internet-facing ALB needs public subnets, and management is the only public tier. Adding a fourth public tier would go beyond the three the challenge specifies | The ALB shares subnets with the bastion. Security groups keep them apart |
| One NAT gateway | The web servers need outbound access to install Apache. One NAT gateway is enough for a PoC and costs half as much as two | If that AZ fails, the other AZ loses outbound access. Listed under availability gaps |
| Amazon Linux 2023, AMI looked up from AWS's public SSM parameter | Current and supported, and no AMI ID is hardcoded | A new AMI only reaches the web servers when instances are replaced |
| AZs picked from those that offer t2.micro | t2 is an older family and isn't offered in every AZ, so this avoids a failed launch | AZ names can differ between accounts |
| Security group rules reference other security groups, not IP ranges | Rules keep working as the ASG replaces instances and IPs change | None for this design |
| SSH through the bastion with agent forwarding | Meets "SSH from the management instance to the ASG" without keeping a private key on the bastion | Anyone with root on the bastion can use a forwarded agent while it's connected. SSM Session Manager would remove SSH completely (improvement plan) |
| One key pair for the bastion and the web servers | Simplest setup for a PoC | Revoking it locks out both tiers. Listed as a security gap |
| Bastion has a regular public IP, not an Elastic IP | The challenge only needs it to be reachable. An Elastic IP is an extra resource | The IP changes if the bastion is stopped or replaced. Get the new one with `terraform output` |
| `ignore_ami_changes` on the bastion | Stops Terraform replacing the bastion every time AWS publishes a new AMI | The bastion has to be patched in place or replaced on purpose |
| ALB deletion protection off, S3 `force_destroy` on | So the PoC can be removed with one `terraform destroy` | Both should be the other way round for anything long-lived |
| Local Terraform state | Anyone can clone and run it without creating a backend first | No locking or shared state. An S3 backend is in the improvement plan |
| Apache install retries, and the ASG waits for the whole VPC | The first instances can boot before the NAT route exists, and a failed install would leave them unhealthy | Slightly slower first deploy |

## Assumptions

- **"3 subnets, spread evenly across two availability zones"** means three subnet tiers, with one /24 per tier in each AZ (6 subnets). Three single subnets can't be spread evenly across two AZs, and an ALB needs subnets in at least two AZs.
- **"Management should be accessible from the internet"** means the management subnets have a route to the internet gateway. The bastion and the ALB are the only things in them that accept inbound traffic.
- **"All other subnets should not be accessible from the internet"** means nothing in them can be reached from outside. Outbound through NAT is allowed for the application tier, because Apache has to be installed from the package repositories.
- **"Web traffic"** means HTTP on port 80. There's no domain or certificate, so HTTPS isn't set up (listed as a gap).
- **The backend tier** is created but left empty. The challenge doesn't put anything in it.
- **"No external traffic"** applies to inbound rules on the web servers. Outbound was tightened separately as one of the improvements.
- **Region** defaults to `us-east-1`. Nothing depends on it.
- **The S3 bucket in the runbook question** is the ALB access log bucket, the only bucket in this environment.

## Notes from the challenge

- **Coalfire modules.** The challenge links to [Coalfire's public `terraform-aws` modules](https://github.com/orgs/Coalfire-CF/repositories?q=visibility:public+terraform-aws). When I checked in December 2026, the Coalfire-CF GitHub organisation only had public Azure and GCP modules, and the Terraform Registry listed none under that namespace. I used terraform-aws-modules instead.
- **No AWS account.** I built and checked everything offline: `terraform validate`, `tflint`, and `terraform test` with a [mocked provider](https://developer.hashicorp.com/terraform/language/tests/mocking).
- **The subnet wording.** "3 subnets, spread evenly across two availability zones" can't be met literally, so I went with three tiers across two AZs and wrote it down as an assumption.
- **Where the ALB goes.** With only one public tier, the ALB had to go in the management subnets, so I noted it as a design decision.
- **Module defaults worth knowing:**
  - The security-group, autoscaling and alb modules add random suffixes to names by default. I turned that off so names stay readable (for example `sre-challenge-poc-web`).
  - The ec2-instance and autoscaling modules already require IMDSv2 by default, so I didn't need to set it.
- **ALB access logs.** AWS checks the bucket policy when access logging is switched on, so the ALB module has to wait for the bucket module (`depends_on`). Otherwise the first apply can fail with an access-denied error. These logs only support SSE-S3 encryption ([AWS docs](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-access-logging.html)).
- **SNS encryption.** I left the alarm topic unencrypted. CloudWatch can't publish to a topic encrypted with the AWS-managed SNS key ([AWS re:Post](https://repost.aws/knowledge-center/cloudwatch-receive-sns-for-alarm-trigger)), and a customer-managed KMS key felt like too much for a PoC.

## Evidence

| File | What it shows |
|---|---|
| [`docs/validation/checks.txt`](docs/validation/checks.txt) | `terraform fmt`, `validate` and `tflint` all clean; `terraform test`: 3 passed, 0 failed |
| [`docs/validation/plan.txt`](docs/validation/plan.txt) | The full plan: 57 resources, with names, CIDRs, ports, instance types and ASG sizes |
| [`terraform/tests/requirements.tftest.hcl`](terraform/tests/requirements.tftest.hcl) | Checks the VPC CIDR, the six /24s, two AZs and ASG min 2 / max 6, and that `admin_cidr = "0.0.0.0/0"` is rejected. t2.micro is visible in the plan |

**What this proves:** the configuration is valid, the modules are wired together correctly, and the planned resources match the requirements.

**What it doesn't prove:** that AWS accepts every value at apply time, or that the user data script installs Apache on a real instance. The [deployment steps](#check-it-works) include the checks I'd run after a real apply.

## Part Two: operational analysis

This section treats the environment above as if it were running and I were the SRE responsible for it.

### Security gaps

1. **No HTTPS.** The ALB only listens on HTTP:80, so traffic isn't encrypted and there's no HTTP-to-HTTPS redirect. Fixing it needs a domain and an ACM certificate.
2. **SSH is the admin path.** Port 22 on the bastion is open to `admin_cidr`, with a single key pair shared by the bastion and the web servers. Agent forwarding means root on the bastion could use the agent of whoever is connected.
3. **No WAF** in front of a public ALB.
4. **Disks are encrypted only if the account's EBS default encryption is turned on.** The launch template and bastion don't set it.
5. **No VPC Flow Logs**, and CloudTrail isn't managed here, so there's limited record of network or API activity.
6. **Outbound HTTPS to anywhere** is still allowed from the web servers and the bastion, because package installs need it. It's tighter than before, but not locked to specific endpoints.
7. **No patching process.** Instances run the AMI they launched with until they're replaced.
8. **Local Terraform state** sits on a laptop: unencrypted, no locking, no access control.
9. **The SNS topic is unencrypted**, as explained above.

### Availability issues

1. **One NAT gateway.** If its AZ goes down, new web servers in either AZ can't install Apache. Scale-out and replacement fail exactly when they're most needed. Running instances keep serving traffic.
2. **The ASG uses EC2 status checks.** If Apache dies but the VM is fine, the ALB stops sending it traffic, but the ASG doesn't replace it. Capacity quietly drops.
3. **No scaling policy.** The group stays at 2 and never uses the 6-host maximum.
4. **Boot depends on the internet.** Every new instance downloads Apache at boot, which is slow and fails if the repositories or the NAT gateway are unavailable.
5. **t2.micro is burstable.** Under sustained load it runs out of CPU credits and is throttled to its baseline ([burstable instances](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/burstable-performance-instances.html)).
6. **One bastion.** If it's down there's no SSH access. The status-check alarm only covers hardware failures. Web traffic isn't affected.
7. **Two AZs only, and ALB deletion protection is off.**

### Cost optimisation

Prices below are us-east-1 on-demand list prices at the time of writing. Check the [VPC](https://aws.amazon.com/vpc/pricing/), [ELB](https://aws.amazon.com/elasticloadbalancing/pricing/) and [EC2](https://aws.amazon.com/ec2/pricing/on-demand/) pricing pages.

1. **The NAT gateway is the biggest cost:** about $0.045/hour (~$33/month) plus $0.045 per GB, mostly to download packages. AL2023 repositories can be reached through a free S3 gateway endpoint ([AWS docs](https://docs.aws.amazon.com/linux/al2023/ug/s3-gateway-endpoints.html)). With that, or a pre-built AMI, the NAT gateway could go.
2. **Public IPv4 addresses** are $0.005/hour each: the NAT gateway, the bastion and the ALB's addresses.
3. **Detailed monitoring** is on for the web servers (an autoscaling module default), which adds CloudWatch metric charges per instance. Basic 5-minute monitoring is enough for this workload.
4. **The bastion runs 24/7.** Stop it when it isn't needed, or remove it in favour of SSM Session Manager.
5. **Instance type.** The challenge requires t2.micro. Outside the challenge, t3.micro or t4g.micro gives more for the same or less money, and a Savings Plan would cover the 2 always-on web servers.
6. **Log storage** already expires after 90 days. Moving older logs to S3 Infrequent Access is a small extra saving.

### Operational shortcomings

1. **No backups.** The web servers are stateless, so that's fine. But the log bucket has versioning only, with no replication, so deleting the bucket loses the logs. The bastion has no snapshots (it's rebuildable).
2. **Limited monitoring.** No memory or disk metrics, and no CloudWatch agent. Apache logs stay on the instance and are lost when it's terminated. Alarm emails only arrive if someone confirmed the subscription.
3. **No CI/CD.** Plans and applies are run by hand from a laptop.
4. **No configuration management or patching.** Changes reach the web servers only through new instances.
5. **Not deployed or load-tested**, so there are no real baselines for alarm thresholds.

## Improvement plan

### Implemented

These three were cheap, low-risk and closed the most obvious gaps, so I built them as part of the challenge:

| # | Change | Where | Gap it closes |
|---|---|---|---|
| 1 | **Tighter security group egress.** Web servers can only send HTTPS out; the bastion can only SSH to the web servers and send HTTPS out. Before, both allowed everything | [`security_groups.tf`](terraform/security_groups.tf) | Unrestricted outbound traffic |
| 2 | **CloudWatch alarms with an SNS topic** (optional email subscription): no healthy web servers (site down), any unhealthy web server for 3 minutes, and bastion system status check failure, which also triggers EC2 auto recovery | [`monitoring.tf`](terraform/monitoring.tf) | No monitoring or alerting |
| 3 | **S3 bucket for ALB access logs**, with a bucket policy (only ELB log delivery can write; TLS 1.2+ required), all public access blocked, versioning, SSE-S3 encryption, and 90-day expiry | [`logging.tf`](terraform/logging.tf), [`load_balancer.tf`](terraform/load_balancer.tf) | No request logs |

### Next, in priority order

| Priority | Change | Area | Why at this priority |
|---|---|---|---|
| 1 | Remote state in S3 with locking (`use_lockfile`) and versioning ([docs](https://developer.hashicorp.com/terraform/language/backend/s3)) | Maintainability, security | Must come before anyone else works on this. Losing or corrupting local state means losing track of everything Terraform manages |
| 2 | Replace SSH with SSM Session Manager ([docs](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager.html)): instance profiles, remove port 22 and the key pair, then remove or stop the bastion | Security, cost | Closes the only inbound admin path and the shared-key problem, adds session logging, and saves the bastion's cost |
| 3 | HTTPS on the ALB with an ACM certificate, redirect HTTP to HTTPS, and add AWS WAF | Security | All user traffic is currently in clear text. Needs a domain |
| 4 | ASG health check type `ELB` and a target-tracking scaling policy ([health checks](https://docs.aws.amazon.com/autoscaling/ec2/userguide/ec2-auto-scaling-health-checks.html)) | Resilience | Makes the ASG replace servers that fail the ALB check, and actually use the 2-6 range. A few settings in `compute.tf` |
| 5 | Pre-built AMI with Apache installed (EC2 Image Builder or Packer), plus ASG instance refresh for rollouts | Resilience, maintainability | Removes the boot-time dependency on the internet. Instances start faster and identically, and patching becomes "build a new AMI, roll it out" |
| 6 | S3 gateway endpoint, then remove the NAT gateway (or one NAT per AZ if outbound internet is still needed) | Cost, resilience | Removes the biggest cost and the single-AZ egress dependency |
| 7 | Protect the log bucket: replication to another account or region ([docs](https://docs.aws.amazon.com/AmazonS3/latest/userguide/replication.html)), `force_destroy = false`, and deny `s3:DeleteBucket` in the bucket policy | Resilience | Versioning doesn't survive deletion of the bucket itself |
| 8 | Encrypt EBS volumes in the launch template and bastion, and turn on VPC Flow Logs | Security | Low effort, makes things auditable |
| 9 | CloudWatch agent for memory, disk and Apache logs. More alarms (ALB 5xx, CPU, CPU credit balance) | Observability | Useful once there's real traffic to set thresholds from |
| 10 | CI pipeline running `fmt`, `validate`, `tflint`, `terraform test` and `plan` on pull requests | Maintainability | Catches mistakes before they reach `dev` |
| 11 | Turn off detailed monitoring, schedule or stop the bastion, consider a Savings Plan | Cost | Small savings, low priority for a PoC |

Items 1 to 3 come first because they reduce the risk of losing control of the environment or exposing it. Items 4 to 7 make it recover on its own. The rest is hardening and cost.

## Runbook

Commands here run from the `terraform/` directory. Where a name is written out, it's the default (`project_name = "sre-challenge"`, `environment = "poc"`).

### Deploying and operating

- **Deploy:** follow [Deployment](#deployment). Always run `terraform plan` and read it before `apply`.
- **Change something:** edit the Terraform, open a pull request into `dev`, then promote it through `dev` → `test` → `stage` → `main`. Run `plan` and `apply` from the branch being deployed.
- **Admin IP changed:** update `admin_cidr` in `terraform.tfvars`, then `terraform apply`.
- **Roll out a new AMI or user data change:** `terraform apply` creates a new launch template version, but running instances keep the old one. Replace them gradually:
  ```bash
  aws autoscaling start-instance-refresh --auto-scaling-group-name "$(terraform output -raw web_asg_name)" \
    --preferences '{"MinHealthyPercentage": 50}'
  ```
- **Where to look:**
  - CloudWatch alarms: `sre-challenge-poc-*`
  - ALB target group health (EC2 console → Target groups → `sre-challenge-poc-web`)
  - ALB access logs: `s3://<bucket>/alb/`, where `terraform output -raw alb_logs_bucket` gives the bucket name
  - On an instance: `/var/log/cloud-init-output.log` (boot and Apache install) and `/var/log/httpd/`

### Responding to an EC2 outage

**Web servers.** The `web-unhealthy-hosts` or `web-no-healthy-hosts` alarm fires.

1. **Check the scope.** Find out which targets are unhealthy, and why:
   ```bash
   TG_ARN=$(aws elbv2 describe-target-groups --names sre-challenge-poc-web --query "TargetGroups[0].TargetGroupArn" --output text)
   aws elbv2 describe-target-health --target-group-arn "$TG_ARN"
   ```
2. **One instance is unhealthy.** SSH in through the bastion and check `systemctl status httpd`, `/var/log/httpd/error_log` and `/var/log/cloud-init-output.log`. Restart Apache if that fixes it. If the instance is broken, tell the ASG to replace it. With EC2 health checks it won't do so on its own (improvement 4 fixes that):
   ```bash
   aws autoscaling set-instance-health --instance-id <id> --health-status Unhealthy
   ```
3. **All instances are unhealthy, or the site is down.** Look for a shared cause:
   - A recent change: launch template, user data or security groups. Roll back with `git revert` and `terraform apply`.
   - New instances failing to install Apache: check `cloud-init-output.log`, the NAT gateway's state, and the web servers' outbound rule.
   - An AZ or service problem: check the AWS Health Dashboard. If one AZ is down, the ASG launches in the other one, as long as the NAT gateway isn't in the failed AZ.
4. **Close out.** Confirm the alarms are back to OK and `curl` the site. Write a short note on cause, fix, and what would stop it happening again.

**Bastion.** Web traffic isn't affected.

- **System status check failed:** the `bastion-system-check` alarm has already triggered EC2 auto recovery ([alarm actions](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/UsingAlarmActions.html)), which moves it to healthy hardware with the same instance ID, disk and public IP. Confirm you can SSH in again.
- **OS problem** (instance status check failing, no SSH): reboot it from the console or with `aws ec2 reboot-instances`.
- **Unrecoverable:** the bastion holds no data, so replace it. The replacement gets a new public IP; `terraform output bastion_public_ip` shows it.
  ```bash
  terraform apply -replace='module.bastion.aws_instance.ignore_ami[0]'
  ```

### Restoring data if the S3 bucket were deleted

The only bucket is the ALB access log bucket. It holds request logs, not application data, so the site keeps working without it. What can be restored depends on what was deleted:

- **Objects deleted or overwritten:** versioning keeps them. A deleted object only gets a delete marker. Remove the marker, or copy back an older version ([restoring previous versions](https://docs.aws.amazon.com/AmazonS3/latest/userguide/RestoringPreviousVersions.html)):
  ```bash
  aws s3api list-object-versions --bucket <bucket> --prefix alb/
  aws s3api delete-object --bucket <bucket> --key <key> --version-id <delete-marker-version-id>
  ```
- **The whole bucket deleted:** S3 only lets a bucket be deleted once every object version is gone, so versioning doesn't help here. **In this design those logs can't be recovered.** To get logging working again:
  1. Run `terraform apply`. It recreates the bucket with the same name, policy and settings, and puts back the ALB's access-log setting if it changed. If the name isn't available yet, wait and retry.
  2. Check new log files appear under `alb/` within a few minutes.
  3. Write down the gap in logs for the time the bucket was missing.

To make a bucket deletion recoverable next time, see improvement 7: replicate to a bucket in another account or region, set `force_destroy = false`, and deny `s3:DeleteBucket` in the bucket policy. A restore would then mean copying the objects back from the replica (`aws s3 sync s3://<replica-bucket>/alb/ s3://<bucket>/alb/`).

## References

**Terraform modules used**

- [terraform-aws-modules/vpc 6.9.0](https://registry.terraform.io/modules/terraform-aws-modules/vpc/aws/6.9.0)
- [terraform-aws-modules/security-group 6.0.0](https://registry.terraform.io/modules/terraform-aws-modules/security-group/aws/6.0.0)
- [terraform-aws-modules/ec2-instance 6.4.1](https://registry.terraform.io/modules/terraform-aws-modules/ec2-instance/aws/6.4.1)
- [terraform-aws-modules/autoscaling 9.3.2](https://registry.terraform.io/modules/terraform-aws-modules/autoscaling/aws/9.3.2)
- [terraform-aws-modules/alb 10.5.1](https://registry.terraform.io/modules/terraform-aws-modules/alb/aws/10.5.1)
- [terraform-aws-modules/s3-bucket 5.18.0](https://registry.terraform.io/modules/terraform-aws-modules/s3-bucket/aws/5.18.0)

**Terraform**

- [Mocking providers in tests](https://developer.hashicorp.com/terraform/language/tests/mocking)
- [S3 backend and state locking](https://developer.hashicorp.com/terraform/language/backend/s3)

**AWS documentation**

- [Amazon Linux 2023 on EC2 (AMI via SSM parameter)](https://docs.aws.amazon.com/linux/al2023/ug/ec2.html)
- [AL2023 package repositories through an S3 gateway endpoint](https://docs.aws.amazon.com/linux/al2023/ug/s3-gateway-endpoints.html)
- [ALB access logs and bucket policy](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-access-logging.html)
- [Security group rules](https://docs.aws.amazon.com/vpc/latest/userguide/security-group-rules.html)
- [NAT gateways](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-nat-gateway.html)
- [CloudWatch alarm actions for EC2 (recover)](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/UsingAlarmActions.html)
- [Burstable performance instances (t2 CPU credits)](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/burstable-performance-instances.html)
- [Auto Scaling health checks](https://docs.aws.amazon.com/autoscaling/ec2/userguide/ec2-auto-scaling-health-checks.html)
- [Setting instance health manually](https://docs.aws.amazon.com/autoscaling/ec2/userguide/set-up-a-custom-health-check.html)
- [S3 versioning](https://docs.aws.amazon.com/AmazonS3/latest/userguide/Versioning.html), [restoring previous versions](https://docs.aws.amazon.com/AmazonS3/latest/userguide/RestoringPreviousVersions.html), [replication](https://docs.aws.amazon.com/AmazonS3/latest/userguide/replication.html)
- [SSM Session Manager](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager.html)
- [CloudWatch alarms and encrypted SNS topics (AWS re:Post)](https://repost.aws/knowledge-center/cloudwatch-receive-sns-for-alarm-trigger)
- Pricing: [VPC](https://aws.amazon.com/vpc/pricing/), [Elastic Load Balancing](https://aws.amazon.com/elasticloadbalancing/pricing/), [EC2 on-demand](https://aws.amazon.com/ec2/pricing/on-demand/)
