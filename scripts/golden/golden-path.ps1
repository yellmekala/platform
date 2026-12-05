# Q4.2 / Q4.5 golden path across the platform: reconcile-ai -> EKA (knowledge) -> ai-gateway (real model) -> approval.
# PAID: one or two gpt-4o-mini calls through the gateway. Start the stack first: bash scripts/golden/up.sh
#
#   .\scripts\golden\golden-path.ps1                    # demo 1: golden path, knowledge OK, gateway ledger linked
#   .\scripts\golden\golden-path.ps1 -EkaDown           # demo 2: EKA edge stopped -> knowledge UNAVAILABLE, job still
#                                                       #         completes with degraded context (fail-open default)
#   add -Pause to stop at each step for a screen recording
#
# Every check throws on failure, so the script exits non-zero unless the whole path held.
param(
    [string]$BaseUrl = "http://localhost:8085",
    [string]$Tenant = "tenant-a",
    [switch]$EkaDown,
    [switch]$Pause
)
$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$platform = Resolve-Path (Join-Path $PSScriptRoot "..\..")

# .env -> process environment (values are never printed)
Get-Content (Join-Path $platform ".env") | Where-Object { $_ -match '^\s*([A-Z0-9_]+)=(.*)$' } | ForEach-Object {
    $null = $_ -match '^\s*([A-Z0-9_]+)=(.*)$'; [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2].Trim('"'))
}
$recon = $env:RECONCILE_AI_DIR
# Ports and the EKA edge container default to the golden stack; override them to run the same path on another stack
# (scripts/golden/local-free.sh uses the int4b ports: 8790 / 8880 / 8780 and platform-int4b-eka-edge-1).
$kcPort  = if ($env:GOLDEN_KC_PORT)  { $env:GOLDEN_KC_PORT }  else { "8190" }
$ekaPort = if ($env:GOLDEN_EKA_PORT) { $env:GOLDEN_EKA_PORT } else { "8080" }
$gwPort  = if ($env:GOLDEN_GW_PORT)  { $env:GOLDEN_GW_PORT }  else { "8280" }
$ekaEdge = if ($env:GOLDEN_EKA_EDGE_CONTAINER) { $env:GOLDEN_EKA_EDGE_CONTAINER } else { "platform-eka-edge-1" }
$evidence = Join-Path $recon "samples\evidence\counterparty-confirmation-BRK-3001.txt"

function Step([string]$title) {
    Write-Host ""; Write-Host "== $title" -ForegroundColor Cyan
    if ($Pause) { Read-Host "   press Enter to continue" | Out-Null }
}
function Check([bool]$ok, [string]$what) {
    if (-not $ok) { throw "CHECK FAILED: $what" }
    Write-Host "   ok: $what" -ForegroundColor Green
}
function UserToken([string]$subject, [string]$role) {
    Push-Location $recon
    try { $t = & "$recon\scripts\generate-local-jwt.ps1" -Subject $subject -Tenant $Tenant -Role $role | Select-Object -Last 1 }
    finally { Pop-Location }
    if (-not $t) { throw "Could not mint a token for $role" }
    return $t
}
function ServiceToken([string]$scope) {
    $secret = if ($Tenant -eq "tenant-a") { $env:KC_SVC_TENANT_A_SECRET } else { $env:KC_SVC_TENANT_B_SECRET }
    $r = Invoke-RestMethod -Method POST -Uri "http://localhost:$kcPort/realms/platform/protocol/openid-connect/token" `
        -Body @{ grant_type = "client_credentials"; client_id = "svc-reconcile-$Tenant"; client_secret = $secret; scope = $scope }
    return $r.access_token
}
function Api([string]$method, [string]$path, [string]$token, $body = $null) {
    $h = @{ Authorization = "Bearer $token" }
    if ($null -ne $body) {
        return Invoke-RestMethod -Method $method -Uri "$BaseUrl$path" -Headers $h -ContentType "application/json" `
            -Body ($body | ConvertTo-Json -Depth 5)
    }
    return Invoke-RestMethod -Method $method -Uri "$BaseUrl$path" -Headers $h
}

Step "1. Tokens: analyst, approvers, SRE (reconcile-ai users) for $Tenant"
$analyst = UserToken "golden-analyst" "RECON_ANALYST"
$sre     = UserToken "golden-sre" "SRE_ADMIN"
Write-Host "   minted"

$marker = "golden-" + [guid]::NewGuid().ToString("N").Substring(0, 12)
if (-not $EkaDown) {
    Step "2. Seed one synthetic fee procedure in EKA as $Tenant's service identity"
    $eka = ServiceToken "aud-eka-api"
    $tmp = Join-Path $env:TEMP "fee-procedure-$marker.md"
    Set-Content -Path $tmp -Encoding UTF8 -Value @"
# Fee deduction procedure ($marker)

When the external amount is lower than the ledger amount by a fixed bank charge, confirm the fee advice from the
counterparty, then propose a fee adjustment. Fees above 1,000 USD go to an L2 approver.
"@
    $up = & curl.exe -s -X POST "http://localhost:$ekaPort/api/v1/documents" -H "Authorization: Bearer $eka" -F "file=@$tmp;type=text/markdown" | ConvertFrom-Json
    Remove-Item $tmp
    $deadline = (Get-Date).AddSeconds(90)
    do { Start-Sleep 2; $d = Invoke-RestMethod "http://localhost:$ekaPort/api/v1/documents/$($up.id)" -Headers @{ Authorization = "Bearer $eka" } }
    while ($d.status -notin @("ready", "failed") -and (Get-Date) -lt $deadline)
    Check ($d.status -eq "ready") "EKA ingested the procedure ($($up.id))"
} else {
    Step "2. Stop the EKA edge to show the deliberate failure"
    docker stop $ekaEdge | Out-Null
    Write-Host "   $ekaEdge stopped"
}

Step "3. Create a break (ledger 50,500.00 vs external 50,000.00 USD) and upload evidence"
$ref = "BRK-GOLD-" + (Get-Date -Format "yyyyMMddHHmmss")
$break = Api POST "/api/v1/breaks" $analyst @{ breakReference = $ref; ledgerAmount = "50500.00"; externalAmount = "50000.00"; currency = "USD" }
$null = & curl.exe -s -X POST "$BaseUrl/api/v1/breaks/$($break.id)/evidence" -H "Authorization: Bearer $analyst" -F "file=@$evidence"
Write-Host "   break $($break.id) ($ref)"

Step "4. Investigate (single call: EKA pre-step, then one governed model call through ai-gateway)"
$job = Api POST "/api/v1/breaks/$($break.id)/investigations" $analyst @{ analystNote = "Variance 500 USD; check bank fees. $marker" }
$deadline = (Get-Date).AddMinutes(3)
do { Start-Sleep 2; $job = Api GET "/api/v1/investigations/$($job.id)" $analyst; Write-Host "   $($job.status) / $($job.stage)" }
while ($job.status -notin @("SUCCEEDED", "FAILED") -and (Get-Date) -lt $deadline)
Check ($job.status -eq "SUCCEEDED") "job SUCCEEDED (was $($job.status) $($job.failureReason))"

Step "5. Knowledge outcome"
Write-Host "   knowledgeOutcome=$($job.knowledgeOutcome) reason=$($job.knowledgeReason) refs=$(@($job.knowledgeRefs).Count)"
if ($EkaDown) {
    Check ($job.knowledgeOutcome -eq "UNAVAILABLE") "EKA down is recorded as UNAVAILABLE (degraded context, visible)"
} else {
    Check ($job.knowledgeOutcome -eq "OK") "knowledge OK"
    Check (@($job.knowledgeRefs).Count -ge 1) "procedure consulted (kb: refs stored apart from evidence)"
}

Step "6. Gateway execution: our ledger rows and the gateway's own ledger"
$calls = @(Api GET "/api/v1/investigations/$($job.id)/gateway-calls" $sre)
$calls | ForEach-Object { Write-Host "   attempt=$($_.attempt) outcome=$($_.outcome) http=$($_.httpStatus) invocation=$($_.invocationId)" }
$okCall = $calls | Where-Object { $_.httpStatus -eq 200 } | Select-Object -First 1
Check ($null -ne $okCall) "one gateway call answered 200"
$gw = ServiceToken "aud-ai-gateway"
$ledger = Invoke-RestMethod "http://localhost:$gwPort/api/v1/invocations/$($okCall.invocationId)" -Headers @{ Authorization = "Bearer $gw" }
Write-Host "   gateway ledger: status=$($ledger.status) certainty=$($ledger.executionCertainty) model=$($ledger.modelKey) usage=$($ledger.usageSource) actualCostUsd=$($ledger.actualCostUsd)"
Check ($ledger.executionCertainty -eq "EXECUTED") "the gateway ledger shows the call EXECUTED for $Tenant"

Step "7. Proposal: citations are evidence only; route decided by the policy gate"
$p = Api GET "/api/v1/proposals/$($job.proposalId)" $analyst
Write-Host "   root cause=$($p.rootCause) confidence=$($p.confidence) citationsValid=$($p.citationsValid) route=$($p.route)"
Check (-not (@($p.citedChunkIds) | Where-Object { $_ -like "kb:*" })) "no procedure ref is cited as evidence"
Check ($p.route -ne "AUTO_RESOLVE") "no auto-resolution"

if ($p.route -ne "MANUAL_REVIEW") {
    Step "8. A different person approves"
    $role = if ($p.route -eq "L2_APPROVAL") { "APPROVER_L2" } else { "APPROVER_L1" }
    $approver = UserToken "golden-approver" $role
    $task = Api GET "/api/v1/approvals" $approver | Where-Object { $_.proposalId -eq $p.id } | Select-Object -First 1
    Check ($null -ne $task) "approval task waiting for $role"
    $null = Api POST "/api/v1/approvals/$($task.id)/decision" $approver @{ decision = "APPROVE"; comment = "Fee advice confirmed." }
    $b = Api GET "/api/v1/breaks/$($break.id)" $analyst
    Check ($b.status -eq "RESOLVED") "break RESOLVED through the single resolution path"
}

Step "9. Audit chain"
$v = Api GET "/api/v1/audit/verify" $sre
Write-Host "   $($v | ConvertTo-Json -Compress)"

if ($EkaDown) { docker start $ekaEdge | Out-Null; Write-Host "   EKA edge restarted" }
Write-Host ""; Write-Host "Golden path complete ($(if ($EkaDown) {'deliberate failure: EKA down'} else {'happy path'}))." -ForegroundColor Green
