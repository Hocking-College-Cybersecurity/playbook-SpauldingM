
#!/bin/bash

# Configuration
BUCKET="spaulding-net2220-backup-1234"
COURSE_DIR="/srv/courselab"
WEB_SERVICE="nginx"
MIN_FREE=10
REGION="us-east-1"

STAMP=$(date -u +%Y-%m-%d_%H-%M-%S)
PREFIX="backups/linux/(hostname)/STAMP"

FAILED=0
REASONS=()

# Failure reporting function
fail() {
    echo "FAIL: $1"
    FAILED=1
    REASONS+=("$1")
}

echo "===== LINUX BACKUP AND HEALTH CHECK ====="

# System Identity
echo "--- System Identity ---"
id
hostname
date

# AWS Authentication
echo "--- AWS Authentication ---"

AWS_OK=0

if ! command -v aws >/dev/null 2>&1; then
    fail "AWS CLI is not installed."

elif ! aws configure list 2>/dev/null |
    grep -Eq 'access_key.*iam-role'; then
    fail "AWS credentials are not from the instance role."

elif aws sts get-caller-identity \
    --region "$REGION" >/dev/null 2>&1; then
    echo "PASS: AWS instance role authentication successful."
    AWS_OK=1
else
    fail "AWS authentication failed."
fi

# Service Status
echo "--- Service Status ---"

for service in sshd nginx; do
    echo "$service:"
    systemctl is-active "$service"
done

# Web Service Health
echo "--- Web Service Health ---"

if systemctl is-active --quiet "$WEB_SERVICE"; then
    echo "PASS: $WEB_SERVICE is running."
else
    fail "$WEB_SERVICE is not running."
fi

# Disk Space
echo "--- Disk Space ---"
df -hT

if [ -d "$COURSE_DIR" ]; then
    USED=(df-P"COURSE_DIR" |
        awk 'NR==2 {gsub(/%/,"",$5); print $5}')

    if [[ "USED"=~[0-9]+ ]]; then
        FREE=$((100 - USED))

        if [ "FREE"-ge"MIN_FREE" ]; then
            echo "PASS: Disk has $FREE% free space."
        else
            fail "Disk has only $FREE% free space."
        fi
    else
        fail "Unable to determine free disk space."
    fi
else
    fail "Course folder does not exist: $COURSE_DIR"
fi

# Listening Ports
echo "--- Listening Ports ---"
ss -tuln

# AWS S3 Backup
echo "--- AWS S3 Backup ---"

if [ "$AWS_OK" -ne 1 ]; then
    fail "Backup skipped because AWS authentication failed."

elif [ ! -d "$COURSE_DIR" ]; then
    fail "Backup skipped because course folder is missing."

elif aws s3 cp "$COURSE_DIR/" \
    "s3://BUCKET/PREFIX/" \
    --recursive \
    --region "$REGION" \
    --only-show-errors; then

    echo "PASS: Course folder backup successful."
    echo "Destination: s3://BUCKET/PREFIX/"
else
    fail "Course folder backup to S3 failed."
fi

# Final Result
echo "===== FINAL RESULT ====="

if [ "$FAILED" -eq 0 ]; then
    echo "PASS: All required checks and backup succeeded."
    echo "Exit Code: 0"
    exit 0
else
    echo "FAIL: One or more required checks failed."

    for reason in "${REASONS[@]}"; do
        echo "Reason: $reason"
    done

    echo "Exit Code: 1"
    exit 1
fi


