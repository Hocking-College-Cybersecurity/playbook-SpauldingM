
# Configuration
$Bucket = "spaulding-net2220-backup-1234"
$CourseDir = "C:\CourseLab"
$WebService = "W3SVC"
$MinFree = 10
$Region = "us-east-1"

$Stamp = (Get-Date).ToUniversalTime().ToString(
    "yyyy-MM-dd_HH-mm-ss"
)

Prefix="backups/windows/env:COMPUTERNAME/$Stamp"

$Failed = $false
$Reasons = @()

# Failure reporting function
function Report-Failure {
    param([string]$Reason)

    Write-Host "FAIL: $Reason" -ForegroundColor Red
    $script:Failed = $true
    $script:Reasons += $Reason
}

Write-Host "===== WINDOWS BACKUP AND HEALTH CHECK ====="

# System Identity
Write-Host "--- System Identity ---"
whoami
hostname
Get-Date

# AWS Authentication
Write-Host "--- AWS Authentication ---"

$AwsOK = $false

if (-not (Get-Command aws -ErrorAction SilentlyContinue)) {
    Report-Failure "AWS CLI is not installed."
}
else {
    AwsConfig=awsconfigurelist2>null
    $ConfigExit = $LASTEXITCODE

    if ($ConfigExit -ne 0 -or
        -not ($AwsConfig -match "access_key.*iam-role")) {

        Report-Failure "AWS credentials are not from the instance role."
    }
    else {
        aws sts get-caller-identity --region $Region *> $null

        if ($LASTEXITCODE -eq 0) {
            Write-Host "PASS: AWS instance role authentication successful." -ForegroundColor Green
            $AwsOK = $true
        }
        else {
            Report-Failure "AWS authentication failed."
        }
    }
}

# Service Status
Write-Host "--- Service Status ---"

Get-Service -Name W3SVC, LanmanServer, WinRM `
    -ErrorAction SilentlyContinue |
    Select-Object Name, Status |
    Format-Table -AutoSize

# Web Service Health
Write-Host "--- Web Service Health ---"

$Service = Get-Service -Name $WebService `
    -ErrorAction SilentlyContinue

if ($Service -and $Service.Status -eq "Running") {
    Write-Host "PASS: IIS web service is running." -ForegroundColor Green
}
else {
    Report-Failure "IIS web service is missing or not running."
}

# Disk Space
Write-Host "--- Disk Space ---"

Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" |
    Select-Object DeviceID,
        @{Name="SizeGB";Expression={
            [math]::Round($_.Size / 1GB, 2)
        }},
        @{Name="FreeGB";Expression={
            [math]::Round($_.FreeSpace / 1GB, 2)
        }} |
    Format-Table -AutoSize

$Drive = [System.IO.Path]::GetPathRoot(
    $CourseDir
).TrimEnd('\')

$Disk = Get-CimInstance Win32_LogicalDisk `
    -Filter "DeviceID='$Drive'"

if ($Disk -and $Disk.Size -gt 0) {

    FreePercent=(Disk.FreeSpace / $Disk.Size) * 100
    DisplayFree=[math]::Round(FreePercent, 2)

    if ($FreePercent -ge $MinFree) {
        Write-Host "PASS: Disk has $DisplayFree% free space." -ForegroundColor Green
    }
    else {
        Report-Failure "Disk has only $DisplayFree% free space."
    }
}
else {
    Report-Failure "Unable to determine free disk space."
}

# Listening Ports
Write-Host "--- Listening TCP Ports ---"

Get-NetTCPConnection -State Listen |
    Select-Object LocalAddress, LocalPort |
    Format-Table -AutoSize

Write-Host "--- UDP Endpoints ---"

Get-NetUDPEndpoint |
    Select-Object LocalAddress, LocalPort |
    Format-Table -AutoSize

# AWS S3 Backup
Write-Host "--- AWS S3 Backup ---"

if (-not $AwsOK) {
    Report-Failure "Backup skipped because AWS authentication failed."
}
elseif (-not (Test-Path -LiteralPath $CourseDir -PathType Container)) {
    Report-Failure "Course folder does not exist: $CourseDir"
}
else {
    aws s3 cp CourseDir"s3://Bucket/$Prefix/" `
        --recursive `
        --region $Region `
        --only-show-errors

    if ($LASTEXITCODE -eq 0) {
        Write-Host "PASS: Course folder backup successful." -ForegroundColor Green
        Write-Host "Destination: s3://Bucket/Prefix/"
    }
    else {
        Report-Failure "Course folder backup to S3 failed."
    }
}

# Final Result
Write-Host "===== FINAL RESULT ====="

if (-not $Failed) {
    Write-Host "PASS: All required checks and backup succeeded." -ForegroundColor Green
    Write-Host "Exit Code: 0"
    exit 0
}
else {
    Write-Host "FAIL: One or more required checks failed." -ForegroundColor Red

    foreach ($Reason in $Reasons) {
        Write-Host "Reason: $Reason"
    }

    Write-Host "Exit Code: 1"
    exit 1
}


