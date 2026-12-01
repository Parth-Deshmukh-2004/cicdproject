# CI/CD Pipeline with Jenkins, Docker, GitHub and AWS EC2

A complete CI/CD pipeline that automatically builds, tests, publishes and deploys a static website. Jenkins runs on an AWS EC2 instance, pulls the code from GitHub, builds a Docker image, pushes it to Docker Hub, and runs it as a container.

## Architecture

```
Developer ──git push──▶ GitHub ──▶ Jenkins (EC2 :8080)
                                      │
                                      ├─ 1. Verify source files
                                      ├─ 2. Build Docker image
                                      ├─ 3. Test the container
                                      ├─ 4. Log in to Docker Hub
                                      ├─ 5. Push image to Docker Hub
                                      └─ 6. Deploy container (EC2 :8081)
```

## Tech stack

| Tool | Purpose |
|---|---|
| AWS EC2 (Amazon Linux) | Hosts Jenkins and Docker |
| Java 21 (Amazon Corretto) | Runtime for Jenkins |
| Jenkins | Runs the pipeline |
| Docker | Builds and runs the container |
| Nginx (alpine) | Serves the website |
| GitHub | Source code hosting |
| Docker Hub | Image registry |

## Repository structure

```
.
├── index.html      # The website
├── Dockerfile      # Container definition
└── README.md
```

## Dockerfile

```dockerfile
FROM nginx:alpine
COPY index.html /usr/share/nginx/html/index.html
EXPOSE 80
```

## Setup guide

### 1. Launch an EC2 instance

Create an Amazon Linux EC2 instance and open these inbound ports in its security group:

| Port | Use |
|---|---|
| 22 | SSH |
| 8080 | Jenkins |
| 8081 | Deployed website |

### 2. Install Java and Jenkins

```bash
sudo yum update -y
sudo dnf install -y fontconfig java-21-amazon-corretto
sudo wget -O /etc/yum.repos.d/jenkins.repo https://pkg.jenkins.io/rpm-stable/jenkins.repo
sudo rpm --import https://pkg.jenkins.io/rpm-stable/jenkins.io-2026.key
sudo dnf install -y jenkins
sudo systemctl start jenkins
sudo systemctl enable jenkins
sudo cat /var/lib/jenkins/secrets/initialAdminPassword
```

### 3. Install Docker and Git

```bash
sudo yum install git -y
sudo yum install docker -y
sudo systemctl start docker
sudo systemctl enable docker
sudo usermod -aG docker jenkins
sudo usermod -aG docker ec2-user
sudo systemctl restart jenkins
```

> Restart Jenkins after adding it to the `docker` group, otherwise builds fail with `permission denied ... docker.sock`.

### 4. Create the project and push it to GitHub

```bash
mkdir cicd-project && cd cicd-project
vi index.html
vi Dockerfile

git init
git add index.html Dockerfile
git commit -m "First commit"
git branch -M main
git remote add origin https://github.com/Parth-Deshmukh-2004/cicdproject.git
git push -u origin main
```

GitHub does not accept account passwords. Create a **Personal Access Token** (Settings → Developer settings → Personal access tokens) and use it as the password when pushing.

### 5. Configure Jenkins

1. Open `http://<EC2-PUBLIC-IP>:8080` and unlock Jenkins with the initial admin password.
2. Install the suggested plugins and create an admin user.
3. On Docker Hub, create an access token with **Read & Write** permission.
4. In Jenkins go to **Manage Jenkins → Credentials → System → Global credentials → Add Credentials**:
   - Kind: Username with password
   - Username: your Docker Hub username
   - Password: the Docker Hub token
   - ID: `dockerhub-creds`

### 6. Create the Jenkins job

1. **New Item** → Freestyle project (for example `Automation-project`).
2. **Source Code Management** → Git → repository URL and branch `*/main`.
3. **Build Environment** → tick **Use secret text(s) or file(s)** → add **Username and password (separated)**:
   - Username Variable: `DOCKERHUB_USER`
   - Password Variable: `DOCKERHUB_TOKEN`
   - Credentials: `dockerhub-creds`
4. **Build Steps** → **Execute shell** → paste the script below.
5. Save and click **Build Now**.

## Deployment script

```bash
#!/bin/bash
set -eu

echo "===================================="
echo "STEP 1: Verify source code"
echo "===================================="

test -s index.html
test -s Dockerfile

echo "Website source files found."

echo "===================================="
echo "STEP 2: Build Docker image"
echo "===================================="

IMAGE="$DOCKERHUB_USER/cloud-messenger-netflix:latest"

docker build --pull -t "$IMAGE" .

echo "Docker image built successfully."

echo "===================================="
echo "STEP 3: Test the Docker image"
echo "===================================="

docker run -d --rm \
    --name cloudflix-test \
    -p 127.0.0.1:18081:80 \
    "$IMAGE"

trap 'docker stop cloudflix-test >/dev/null 2>&1 || true' EXIT

sleep 3

curl -fsS http://127.0.0.1:18081/ -o /tmp/cloudflix-test.html

if grep -qi "<html" /tmp/cloudflix-test.html; then
    echo "Website test passed."
else
    echo "ERROR: The website did not return valid HTML."
    cat /tmp/cloudflix-test.html
    exit 1
fi

docker stop cloudflix-test >/dev/null 2>&1 || true
trap - EXIT

echo "Test container cleaned up successfully."

echo "===================================="
echo "STEP 4: Login to Docker Hub"
echo "===================================="

printf '%s' "$DOCKERHUB_TOKEN" | \
    docker login \
        --username "$DOCKERHUB_USER" \
        --password-stdin

echo "Docker Hub login successful."

echo "===================================="
echo "STEP 5: Push image to Docker Hub"
echo "===================================="

docker push "$IMAGE"

docker logout

echo "Image pushed successfully."

echo "===================================="
echo "STEP 6: Deploy container"
echo "===================================="

docker rm -f cloudflix || true

docker run -d \
    --name cloudflix \
    --restart unless-stopped \
    -p 8081:80 \
    "$IMAGE"

echo "===================================="
echo "CI/CD PIPELINE COMPLETED"
echo "===================================="

docker ps --filter "name=cloudflix" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
```

### What each stage does

| Stage | Description |
|---|---|
| 1. Verify | Confirms `index.html` and `Dockerfile` exist and are not empty |
| 2. Build | Builds the image `DOCKERHUB_USER/cloud-messenger-netflix:latest` |
| 3. Test | Starts a temporary container on `127.0.0.1:18081` and checks it returns HTML |
| 4. Login | Logs in to Docker Hub with the token (read from stdin, never printed) |
| 5. Push | Pushes the image to Docker Hub and logs out |
| 6. Deploy | Replaces the old `cloudflix` container with the new one on port 8081 |

## Result

When the build succeeds, the console ends with `CI/CD PIPELINE COMPLETED` and the site is available at:

```
http://<EC2-PUBLIC-IP>:8081
```

## Troubleshooting

| Error | Cause | Fix |
|---|---|---|
| `No match for argument: jenkins` | The Jenkins repo file is missing | Download `jenkins.repo` into `/etc/yum.repos.d/` |
| `permission denied ... docker.sock` | Jenkins started before joining the `docker` group | `sudo usermod -aG docker jenkins` then `sudo systemctl restart jenkins` |
| `"/neon-login.html": not found` | The file in the Dockerfile is not in the repo | Use a file that is committed, such as `index.html` |
| `unknown instruction: EOF` | A stray `EOF` line is inside the Dockerfile | Delete that line |
| `DOCKERHUB_TOKEN: unbound variable` | Credentials are not bound to the job | Add the credentials binding under Build Environment |
| Site does not load on 8081 | Port is closed | Open TCP 8081 in the EC2 security group |

## Future improvements

- Add a GitHub webhook so each push triggers a build automatically
- Move the pipeline into a `Jenkinsfile` stored in the repository
- Tag images with the build number as well as `latest`
- Add HTTPS with a domain name and reverse proxy
- Attach an Elastic IP so the address does not change after a restart

## Author

Parth Deshmukh
