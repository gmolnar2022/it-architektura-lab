# Local pilot only. Uses existing Az PowerShell context. No Azure credentials are transmitted.
param([string]$Server = 'http://127.0.0.1:8000', [switch]$NoPublicIpLookup)
$ErrorActionPreference = 'Stop'
if ($Server -ne 'http://127.0.0.1:8000') { throw 'This prototype only supports the local loopback server.' }
if (-not (Get-Command Get-AzVM -ErrorAction SilentlyContinue)) { throw 'Az.Compute is required.' }
$context = Get-AzContext
if (-not $context -or -not $context.Subscription.Id) { throw 'Run Connect-AzAccount and select the correct subscription first.' }
$secret = Read-Host 'Pilot token' -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
try { $token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
$headers = @{ Authorization = "Bearer $token" }
function Send-Exam($route, $data) {
    Invoke-RestMethod -Uri "$Server/$route" -Method Post -Headers $headers -ContentType 'application/json' -Body (ConvertTo-Json -InputObject $data -Depth 12 -Compress) -TimeoutSec 15
}
function Get-ResourceParts([string]$id) {
    $p = $id.Trim('/').Split('/')
    if ($p.Count -lt 8) { throw 'Invalid Azure resource ID.' }
    @{ Group = $p[3]; Name = $p[-1] }
}
function Get-ExamPublicIp {
    if ($NoPublicIpLookup) { return $null }
    try {
        $answer = Invoke-RestMethod -Uri 'https://api.ipify.org?format=json' -TimeoutSec 6
        $ip = $null
        if ([Net.IPAddress]::TryParse([string]$answer.ip,[ref]$ip) -and $ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) { return $ip.ToString() }
    } catch { Write-Warning 'Public IPv4 lookup failed. IP criterion may require review.' }
    return $null
}
function Collect-Evidence($job) {
    $ctx = Get-AzContext
    if (-not $ctx -or -not $ctx.Subscription.Id) { throw 'No Azure subscription context.' }
    $sub = [string]$ctx.Subscription.Id
    if ($job.subscription -and $job.subscription -ne $sub) { throw 'Azure subscription has changed.' }
    $vms = @(Get-AzVM -ErrorAction Stop)
    if ($job.kind -eq 'precheck') { return @{subscription=$sub; vmCount=$vms.Count; publicIp=(Get-ExamPublicIp)} }
    $matches = @($vms | Where-Object { $_.Name -ieq $job.vmName })
    if ($matches.Count -gt 1) { throw 'More than one VM with the expected name.' }
    if ($matches.Count -eq 0) { return @{subscription=$sub; found=$false; rules=@()} }
    $vm = $matches[0]
    if ($job.kind -eq 'vm') {
        $status = Get-AzVM -ResourceGroupName $vm.ResourceGroupName -Name $vm.Name -Status
        $image = $vm.StorageProfile.ImageReference
        return @{subscription=$sub; found=$true; name=$vm.Name; publisher=$image.Publisher; offer=$image.Offer; sku=$image.Sku; powerState=($status.Statuses | Where-Object {$_.Code -like 'PowerState/*'} | Select-Object -First 1 -ExpandProperty Code)}
    }
    if ($vm.NetworkProfile.NetworkInterfaces.Count -ne 1) { throw 'Pilot expects exactly one NIC.' }
    $parts = Get-ResourceParts $vm.NetworkProfile.NetworkInterfaces[0].Id
    $nic = Get-AzNetworkInterface -ResourceGroupName $parts.Group -Name $parts.Name
    if ($job.kind -eq 'nsg') {
        $rules = @(); $nsgName = $null
        if ($nic.NetworkSecurityGroup.Id) {
            $parts = Get-ResourceParts $nic.NetworkSecurityGroup.Id
            $nsg = Get-AzNetworkSecurityGroup -ResourceGroupName $parts.Group -Name $parts.Name
            $nsgName = $nsg.Name
            $rules = @($nsg.SecurityRules | ForEach-Object { @{name=$_.Name; direction=[string]$_.Direction; access=[string]$_.Access; protocol=[string]$_.Protocol; ports=@($_.DestinationPortRange | ForEach-Object {[string]$_}); sources=@($_.SourceAddressPrefix | ForEach-Object {[string]$_}); priority=$_.Priority} })
        }
        return @{subscription=$sub; found=$true; nsg=$nsgName; rules=$rules; publicIp=(Get-ExamPublicIp)}
    }
    if ($job.kind -eq 'web') {
        $ips = @($nic.IpConfigurations | Where-Object {$_.PublicIpAddress.Id})
        if ($ips.Count -ne 1) { return @{subscription=$sub; httpStatus=0; body=''; note='No single public IP.'} }
        $parts = Get-ResourceParts $ips[0].PublicIpAddress.Id
        $pip = Get-AzPublicIpAddress -ResourceGroupName $parts.Group -Name $parts.Name
        $address = [string]$pip.IpAddress
        $parsed = $null
        if (-not [Net.IPAddress]::TryParse($address,[ref]$parsed) -or $parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) { throw 'Expected public IPv4 address.' }
        try {
            $response = Invoke-WebRequest -Uri "http://${address}:8080/" -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 10
            $content = [string]$response.Content
            return @{subscription=$sub; httpStatus=[int]$response.StatusCode; body=$content.Substring(0,[Math]::Min(4000,$content.Length))}
        } catch { return @{subscription=$sub; httpStatus=0; body=''; note='HTTP request failed; review may be needed.'} }
    }
    throw 'Unknown validation module.'
}
Write-Host 'Exam client connected. Keep this PowerShell window open. Ctrl+C to stop.'
while ($true) {
    try {
        $job = (Send-Exam 'claim' @{}).job
        if ($job) {
            Write-Host ('Collecting: ' + $job.kind)
            try { $evidence = Collect-Evidence $job } catch { Write-Warning $_.Exception.Message; $evidence = @{error='Azure or network query failed; inspect local console.'} }
            $null = Send-Exam 'result' @{id=$job.id; evidence=$evidence}
            Write-Host 'Evidence saved.'
        }
    } catch { Write-Warning $_.Exception.Message }
    Start-Sleep -Seconds 2
}
