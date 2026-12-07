# Exam helper v0.6.1: agreed size list and optional -VMSize (existing deployment engine retained).
# Az PowerShell only; no automatic deletion of resource groups; no plaintext password.
param(
    [ValidateSet('Win11','winsrv2025','debian12')][string]$OS,
    [ValidatePattern('^[a-z][a-z0-9-]{0,13}[a-z0-9]$')][string]$VMName,
    [ValidateRange(1,4)][int]$TopRegions=4,
    [ValidateRange(1,5)][int]$TopSizes=4,
    [ValidateSet('Standard_B2ms','Standard_B2s','Standard_D2s_v5','Standard_D2ds_v5','Standard_B2ats_v2','Standard_B1s','Standard_B1ls')][string]$VMSize,
    [string]$SourceIPv4,
    [string]$SubscriptionId,
    [string]$ResourceGroupName,
    [switch]$AllowAnySource,
    [ValidateSet('Auto','Standard','TrustedLaunch')][string]$SecurityType='Auto'
)
$ErrorActionPreference='Stop'
if(-not $OS){
    do { $OS=switch(Read-Host '1=Win11, 2=Windows Server 2025, 3=Debian 12'){'1'{'Win11'} '2'{'winsrv2025'} '3'{'debian12'} default{$null}} } until($OS)
}
$preferred=if($OS -eq 'debian12'){
    @('Standard_B2ats_v2','Standard_B1s','Standard_B1ls')
}else{
    @('Standard_B2ms','Standard_B2s','Standard_D2s_v5','Standard_D2ds_v5')
}
if($VMSize -and $VMSize -notin $preferred){throw ('VM size '+$VMSize+' is not allowed for '+$OS+'. Choose: '+($preferred -join ', '))}
if($VMSize){$preferred=@($preferred | Where-Object {$_ -eq $VMSize})}
if(-not $VMName){ $VMName=Read-Host 'Exact lowercase VM name from exam page' }
if($VMName -cnotmatch '^[a-z][a-z0-9-]{0,13}[a-z0-9]$'){throw 'Use 2-15 lowercase letters/digits/hyphens, first character a letter, last alphanumeric.'}
# Ask for the resource group before the potentially slow region/SKU search.
if(-not $ResourceGroupName){
    $defaultRG='rg-'+$VMName
    $ResourceGroupName=Read-Host ('Resource group name (default '+$defaultRG+')')
    if([string]::IsNullOrWhiteSpace($ResourceGroupName)){$ResourceGroupName=$defaultRG}
}
$rg=$ResourceGroupName.Trim()
if($rg.Length -gt 90 -or $rg -notmatch '^[a-zA-Z0-9_().-]+$' -or $rg.EndsWith('.')){
    throw 'Invalid resource group name. Use 1-90 letters, digits, underscores, hyphens, parentheses or dots; do not end with a dot.'
}
$ctx=Get-AzContext
if(-not $ctx -or -not $ctx.Subscription.Id){throw 'Run Connect-AzAccount first.'}
if($SubscriptionId){$ctx=Set-AzContext -SubscriptionId $SubscriptionId -ErrorAction Stop}
Write-Host ('Subscription: '+$ctx.Subscription.Name+' / '+$ctx.Subscription.Id)
if(@(Get-AzVM -DefaultProfile $ctx | Where-Object Name -eq $VMName).Count){throw 'VM name already exists. Inspect it; this helper does not overwrite existing VMs.'}
# An existing resource group may be reused, but never overwrite existing exam resources.
$existingRG=Get-AzResourceGroup -DefaultProfile $ctx | Where-Object ResourceGroupName -eq $rg | Select-Object -First 1
if($existingRG){
    $reserved=@($VMName,($VMName+'-nsg'),($VMName+'-vnet'),($VMName+'-pip'),($VMName+'-nic'),($VMName+'-osdisk'))
    $conflicts=@(Get-AzResource -ResourceGroupName $rg -DefaultProfile $ctx | Where-Object {$_.Name -in $reserved})
    if($conflicts.Count){throw ('Existing resources with the same names in '+$rg+'. Choose a different resource group or inspect existing resources. Nothing has been deleted.')}
    Write-Warning ('Existing resource group: '+$rg+'. For the exam, prefer a new dedicated group. Do not mix other course resources.')
    if ((Read-Host 'Reuse this existing group? [y/N]') -notmatch '^(y|yes)$') { Write-Host 'Cancelled. Choose a new group when restarting.'; return }
}
function Test-SingleIPv4([string]$Value){
    $parsed=$null
    return ($Value -match '^\d{1,3}(\.\d{1,3}){3}$' -and [Net.IPAddress]::TryParse($Value,[ref]$parsed) -and $parsed.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork)
}
if($AllowAnySource -and $SourceIPv4){throw 'Use either -SourceIPv4 or -AllowAnySource, not both.'}
$source=$null
if($AllowAnySource){$source='*'}
elseif($SourceIPv4){
    $SourceIPv4=$SourceIPv4.Trim()
    if(-not (Test-SingleIPv4 $SourceIPv4)){throw 'SourceIPv4 must be a single IPv4 address.'}
    $source=([Net.IPAddress]::Parse($SourceIPv4)).ToString()+'/32'
    Write-Host ('Using exam precheck / supplied IPv4: '+$SourceIPv4)
}else{
    $inCloudShell=($env:ACC_CLOUD -or $env:AZUREPS_HOST_ENVIRONMENT -match 'CloudShell' -or $env:CLOUD_SHELL)
    if($inCloudShell){Write-Warning 'Cloud Shell detected: its public IP is not your local workstation IP. Use the exam page command if available.'}
    else{
        Write-Host 'Detecting your public IPv4 automatically...'
        try{
            $detected=([string](Invoke-RestMethod -Uri 'https://api.ipify.org' -TimeoutSec 10 -ErrorAction Stop)).Trim()
            if(Test-SingleIPv4 $detected){$source=([Net.IPAddress]::Parse($detected)).ToString()+'/32';Write-Host ('Detected public IPv4: '+$detected)}
            else{Write-Warning 'Public IPv4 detection returned an invalid value.'}
        }catch{Write-Warning ('Public IPv4 detection failed: '+$_.Exception.Message)}
    }
    if(-not $source){
        Write-Warning 'Opening SSH/RDP to any source exposes the VM to the internet. Prefer running the helper locally or using the exam page command.'
        if((Read-Host 'Allow any source temporarily? [y/N]') -notmatch '^(y|yes)$'){Write-Host 'Cancelled. No resources created.';return}
        $source='*'
    }
}
if($source -eq '*'){Write-Warning 'SSH/RDP will be open to any source. Use a strong unique password and restrict the NSG immediately if the exam requires it.'}
$regions=@('westeurope','swedencentral','northeurope','germanywestcentral') | Select-Object -First $TopRegions
$minRam=if($OS -eq 'debian12'){0.5}else{4.0}
$maxRam=if($OS -eq 'debian12'){1.0}else{8.0}
$minCpu=if($OS -eq 'debian12'){1}else{2}
Write-Host ('Querying selected x64 VM sizes: '+($preferred -join ', ')) -ForegroundColor Cyan
Write-Host 'Availability check may take a few minutes. This is not a capacity, price or quota guarantee.'
$skus=@(Get-AzComputeResourceSku -DefaultProfile $ctx | Where-Object {$_.ResourceType -eq 'virtualMachines' -and $_.Name -in $preferred})
$rows=@();$id=0
foreach($region in $regions){
    $eligible=@(foreach($sku in $skus){
        if($sku.Locations -notcontains $region){continue}
        if(@($sku.Restrictions | Where-Object {$_.Type -eq 'Location' -and ((-not $_.RestrictionInfo.Locations -and -not $_.Values) -or $_.RestrictionInfo.Locations -contains $region -or $_.Values -contains $region)}).Count){continue}
        $cap=@{};foreach($c in $sku.Capabilities){$cap[$c.Name]=$c.Value}
        $cpu=0;$ram=0.0
        if(-not [int]::TryParse([string]$cap['vCPUs'],[ref]$cpu)){continue}
        if(-not [double]::TryParse(([string]$cap['MemoryGB']).Replace(',','.'),[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$ram)){continue}
        $generations=([string]$cap['HyperVGenerations']) -split '[,; ]+' | Where-Object {$_}
        if($cpu -lt $minCpu -or $cpu -gt 4 -or $ram -lt $minRam -or $ram -gt $maxRam -or $cap['CpuArchitectureType'] -ne 'x64'){continue}
        if($OS -eq 'Win11' -and 'V2' -notin $generations){continue}
        if('V1' -notin $generations -and 'V2' -notin $generations){continue}
        $rank=[array]::IndexOf($preferred,[string]$sku.Name)
        if($rank -lt 0){continue}
        [pscustomobject]@{Region=$region;VMSize=$sku.Name;Rank=$rank;vCPU=$cpu;RAM_GB=$ram;Generations=@($generations);TrustedLaunchDisabled=([string]$cap['TrustedLaunchDisabled'] -eq 'True')}
    }) | Sort-Object Rank,vCPU,RAM_GB,VMSize
    foreach($r in ($eligible|Select-Object -First $TopSizes)){
        $id++;$rows+= [pscustomobject]@{ID=$id;Region=$r.Region;VMSize=$r.VMSize;vCPU=$r.vCPU;RAM_GB=$r.RAM_GB;Generations=$r.Generations;TrustedLaunchDisabled=$r.TrustedLaunchDisabled;Attempts=0;LastResult='Not tried'}
    }
}
if(-not $rows.Count){throw ('No compatible candidates for '+($preferred -join ', ')+'. Try without -VMSize or use the Bash helper / Azure Portal.')}

# The region/SKU search above runs once. Retries reuse $rows in this process.
function Get-ExamVmState {
    param([string]$Group,[string]$Name,$Context)
    try {
        # A successful group list distinguishes absence from a failed GET request.
        $vm=@(Get-AzVM -ResourceGroupName $Group -DefaultProfile $Context -ErrorAction Stop | Where-Object Name -eq $Name)
        if($vm.Count -eq 0){return [pscustomobject]@{State='Absent';VM=$null;Detail='VM not listed'}}
        if($vm.Count -ne 1){return [pscustomobject]@{State='Unknown';VM=$null;Detail='Unexpected VM list'}}
        $actual=$vm[0]
        if($actual.ProvisioningState -eq 'Failed'){return [pscustomobject]@{State='Failed';VM=$actual;Detail='ProvisioningState/failed'}}
        $status=Get-AzVM -ResourceGroupName $Group -Name $Name -Status -DefaultProfile $Context -ErrorAction Stop
        $codes=@($status.Statuses | ForEach-Object {$_.Code})
        $detail=(@($actual.ProvisioningState)+$codes) -join ', '
        if($codes -contains 'ProvisioningState/failed'){return [pscustomobject]@{State='Failed';VM=$actual;Detail=$detail}}
        if(($actual.ProvisioningState -eq 'Succeeded' -or $codes -contains 'ProvisioningState/succeeded') -and $codes -contains 'PowerState/running'){
            return [pscustomobject]@{State='Running';VM=$actual;Detail=$detail;PowerRunning=$true}
        }
        return [pscustomobject]@{State='Pending';VM=$actual;Detail=$detail;PowerRunning=($codes -contains 'PowerState/running')}
    } catch {return [pscustomobject]@{State='Unknown';VM=$null;Detail=$_.Exception.Message}}
}
# A short TCP probe, not an SSH/RDP login test; works in Windows PowerShell 5.1.
function Test-ExamTcpPort([string]$Address,[int]$Port){
    $client=$null;$pending=$null
    try{
        $client=New-Object System.Net.Sockets.TcpClient
        $pending=$client.BeginConnect($Address,$Port,$null,$null)
        if(-not $pending.AsyncWaitHandle.WaitOne(1200)){return $false}
        $client.EndConnect($pending)
        return $client.Connected
    }catch{return $false}
    finally{if($client){$client.Close()};if($pending){$pending.AsyncWaitHandle.Close()}}
}
function Test-KnownRejection($Record){
    if(-not $Record){return $false}
    # Do NOT infer rejection from a generic HttpRequestException or a timeout.
    $e=$Record.Exception
    while($e){
        try {
            $code=[string]$e.Body.Code
            if($code -match '^(BadRequest|InvalidParameter|InvalidTemplateDeployment|RequestDisallowedByPolicy|SkuNotAvailable|QuotaExceeded|OperationNotAllowed|AuthorizationFailed)$'){return $true}
            if($null -ne $e.Response -and [int]$e.Response.StatusCode -in @(400,403)){return $true}
            if($null -ne $e.StatusCode -and [int]$e.StatusCode -in @(400,403)){return $true}
        }catch{}
        $e=$e.InnerException
    }
    return ($Record.ToString() -match '(?im)\bErrorCode\s*:\s*(BadRequest|InvalidParameter|RequestDisallowedByPolicy|SkuNotAvailable|QuotaExceeded|OperationNotAllowed|AuthorizationFailed)\b')
}
function Test-AttemptTag($Resource,[string]$Attempt){
    if($null -eq $Resource){return $false}
    # Az.Compute/Az.Resources expose Tags; several Az.Network models expose Tag.
    foreach($property in @('Tags','Tag')){
        $tagProperty=$Resource.PSObject.Properties[$property]
        if($tagProperty -and $tagProperty.Value -and [string]$tagProperty.Value['itarchInstallAttempt'] -eq $Attempt){return $true}
    }
    return $false
}
function Remove-ExamAttemptResources {
    param([string]$Group,[string]$Name,[string]$Attempt,[string]$Stem,$Context,[datetime]$Since,[switch]$KeepNetwork)
    # Never remove the entire group. Only the exact tagged resources of this attempt.
    # The OS disk has a random attempt-specific name and may not inherit the VM tag.
    # Remove it only when its creation time and attachment state can also be verified.
    $state=Get-ExamVmState -Group $Group -Name $Name -Context $Context
    if($state.State -notin @('Absent','Failed')){Write-Warning ('Cleanup blocked: VM state '+$state.State);return $false}
    $inventory=@(Get-AzResource -ResourceGroupName $Group -DefaultProfile $Context -ErrorAction Stop)
    $expected=@(
        @{Type='Microsoft.Compute/virtualMachines';Name=$Name},
        @{Type='Microsoft.Network/networkInterfaces';Name=($Stem+'-nic')},
        @{Type='Microsoft.Compute/disks';Name=($Stem+'-osdisk')},
        @{Type='Microsoft.Network/publicIPAddresses';Name=($Stem+'-pip')},
        @{Type='Microsoft.Network/virtualNetworks';Name=($Stem+'-vnet')},
        @{Type='Microsoft.Network/networkSecurityGroups';Name=($Stem+'-nsg')}
    )
    if($KeepNetwork){$expected=@($expected | Where-Object {$_.Type -like 'Microsoft.Compute/*'})}
    $targets=@(foreach($item in $expected){
        $resource=$inventory | Where-Object {$_.Name -eq $item.Name -and $_.ResourceType -eq $item.Type} | Select-Object -First 1
        if(-not $resource){continue}
        if(Test-AttemptTag $resource $Attempt){$resource;continue}
        if($item.Type -eq 'Microsoft.Compute/disks'){
            $disk=Get-AzDisk -ResourceGroupName $Group -DiskName $item.Name -DefaultProfile $Context -ErrorAction Stop
            $created=$disk.TimeCreated
            $owner=[string]$disk.ManagedBy
            $vmId=if($state.VM){[string]$state.VM.Id}else{''}
            if($created -and ([datetime]$created).ToUniversalTime() -ge $Since.AddSeconds(-5) -and (-not $owner -or ($vmId -and $owner -eq $vmId))){$resource;continue}
        }
        Write-Warning ('Skipping resource with unconfirmed ownership: '+$resource.Name)
    })
    if($state.State -eq 'Failed' -and @($targets | Where-Object ResourceType -eq 'Microsoft.Compute/virtualMachines').Count -eq 0){Write-Warning 'Failed VM ownership not confirmed. Cleanup blocked.';return $false}
    if(-not $targets.Count){
        $matches=@(foreach($item in $expected){$inventory | Where-Object {$_.Name -eq $item.Name -and $_.ResourceType -eq $item.Type}})
        if($matches.Count){Write-Warning 'Matching resources remain, but ownership could not be verified.';return $false}
        Write-Host 'No resources to remove.';return $true
    }
    Write-Warning ('Only resources from attempt '+$Attempt+' will be removed. The resource group and unrelated resources stay intact.')
    $targets | Select-Object Name,ResourceType | Format-Table -AutoSize | Out-Host
    if((Read-Host 'Delete the listed failed-attempt resources? [y/N]') -notmatch '^(y|yes)$'){Write-Host 'Resources retained.';return $false}
    foreach($resource in $targets){
        # Recheck the VM before deleting a VM or its dependencies.
        $state=Get-ExamVmState -Group $Group -Name $Name -Context $Context
        if($state.State -notin @('Absent','Failed')){Write-Warning 'VM state changed. Cleanup stopped.';return $false}
        if($resource.ResourceType -ne 'Microsoft.Compute/virtualMachines' -and $state.State -ne 'Absent'){Write-Warning 'Failed VM still exists. Cleanup stopped.';return $false}
        $fresh=@(Get-AzResource -ResourceGroupName $Group -DefaultProfile $Context -ErrorAction Stop | Where-Object ResourceId -eq $resource.ResourceId)
        if(-not $fresh.Count){continue}
        if($resource.ResourceType -eq 'Microsoft.Compute/disks'){
            $disk=Get-AzDisk -ResourceGroupName $Group -DiskName $resource.Name -DefaultProfile $Context -ErrorAction Stop
            if($disk.ManagedBy -or $disk.ManagedByExtended -or -not $disk.TimeCreated -or ([datetime]$disk.TimeCreated).ToUniversalTime() -lt $Since.AddSeconds(-5)){
                Write-Warning 'Disk ownership or attachment cannot be safely verified; leaving it untouched.';continue
            }
        }elseif(-not (Test-AttemptTag $fresh[0] $Attempt)){Write-Warning ('Ownership changed: '+$resource.Name);continue}
        try{
            Write-Host ('Removing '+$resource.Name+' ...')
            $null=Remove-AzResource -ResourceId $resource.ResourceId -Force -DefaultProfile $Context -ErrorAction Stop
        }catch{Write-Warning ('Removal failed: '+$resource.Name+' / '+$_.Exception.Message);return $false}
    }
    $after=@(Get-AzResource -ResourceGroupName $Group -DefaultProfile $Context -ErrorAction Stop)
    $remaining=@(foreach($item in $expected){$after | Where-Object {$_.Name -eq $item.Name -and $_.ResourceType -eq $item.Type}})
    if($remaining.Count){Write-Warning 'Some resources remain; inspect them before retrying.';return $false}
    Write-Host 'Selected failed-attempt resources removed. Resource group retained.'
    return $true
}


# Cache marketplace SKU discovery by region and OS. Actual image metadata is checked on selection.
$imageSkuCache=@{}
$imageMetadataCache=@{}
function Get-ExamImageChoices($Row){
    $key=$Row.Region+'|'+$OS
    if(-not $imageSkuCache.ContainsKey($key)){
        $offers=switch($OS){
            'Win11'{@(@{Publisher='MicrosoftWindowsDesktop';Offer='windows-11';Priority=0})}
            'winsrv2025'{@(@{Publisher='MicrosoftWindowsServer';Offer='WindowsServer';Priority=0})}
            'debian12'{@(@{Publisher='Debian';Offer='debian-12';Priority=0},@{Publisher='Debian';Offer='debian-13';Priority=1},@{Publisher='Debian';Offer='debian-11';Priority=2})}
        }
        $found=@(foreach($o in $offers){
            try{$entries=@(Get-AzVMImageSku -Location $Row.Region -PublisherName $o.Publisher -Offer $o.Offer -DefaultProfile $ctx -ErrorAction Stop)}
            catch{Write-Warning ('Image catalog unavailable: '+$o.Offer+' / '+$_.Exception.Message);continue}
            foreach($entry in $entries){
                $skuName=[string]$entry.Skus
                if($skuName -match 'arm64|aarch64|preview|beta|daily|avd|multi.?session|core|nanoserver'){continue}
                $rank=999
                switch($OS){
                    'Win11'{
                        # Supported Pro first; then supported Enterprise; older releases explicitly marked.
                        if($skuName -notmatch '^win11-(\d{2}h[12])-(pro|ent)(-g2)?$'){continue}
                        $release=$Matches[1];$edition=$Matches[2]
                        $rank=switch($release){'25h2'{if($edition -eq 'pro'){0}else{10}} '24h2'{if($edition -eq 'ent'){11}else{80}} '23h2'{90} '22h2'{91} default{if($release -match '^2[6-9]h[12]$'){if($edition -eq 'pro'){2}else{12}}else{95}}}
                    }
                    'winsrv2025'{
                        if($skuName -notmatch '^2025-datacenter(?:-|$)'){continue}
                        $rank=if($skuName -match 'g2|gen2'){0}elseif($skuName -eq '2025-datacenter'){1}elseif($skuName -match 'azure-edition'){2}else{3}
                    }
                    'debian12'{
                        if($skuName -notmatch '^(11|12|13)(-gen2|-gen1)?$'){continue}
                        $rank=10*[int]$o.Priority+$(if($skuName -match 'gen2'){0}else{1})
                    }
                }
                if($rank -eq 999){continue}
                [pscustomobject]@{Publisher=$o.Publisher;Offer=$o.Offer;Sku=$skuName;Rank=$rank;Legacy=($OS -eq 'Win11' -and $rank -ge 80) -or ($o.Offer -eq 'debian-11')}
            }
        })
        $imageSkuCache[$key]=@($found | Sort-Object Rank,Sku)
    }
    $imageSkuCache[$key]
}
# Query a concrete build, rather than assuming every Az.Compute version resolves latest identically.
$imageBuildCache=@{}
function Get-ExamImageBuilds($Row,$Item){
    $key=$Row.Region+'|'+$Item.Publisher+'|'+$Item.Offer+'|'+$Item.Sku
    if(-not $imageBuildCache.ContainsKey($key)){
        $imageBuildCache[$key]=@(Get-AzVMImage -Location $Row.Region -PublisherName $Item.Publisher -Offer $Item.Offer -Skus $Item.Sku -DefaultProfile $ctx -ErrorAction Stop | Where-Object {$_.Version -match '^\d+(\.\d+){1,3}$'} | Sort-Object -Property @{Expression={try{[version]$_.Version}catch{[version]'0.0'}}} -Descending)
    }
    $imageBuildCache[$key]
}
function Get-ExamImageMetadata($Row,$Item,[string]$Build){
    $key=$Row.Region+'|'+$Item.Publisher+'|'+$Item.Offer+'|'+$Item.Sku+'|'+$Build
    if($imageMetadataCache.ContainsKey($key)){return $imageMetadataCache[$key]}
    $detail=@(Get-AzVMImage -Location $Row.Region -PublisherName $Item.Publisher -Offer $Item.Offer -Skus $Item.Sku -Version $Build -DefaultProfile $ctx -ErrorAction Stop)
    if($detail.Count -ne 1){throw ('Expected one image build; received '+$detail.Count)}
    $raw=$detail[0]
    $generation=([string]$raw.HyperVGeneration).Trim().ToUpperInvariant()
    $arch=([string]$raw.Architecture).Trim().ToLowerInvariant()
    $features=@($raw.Features | Where-Object {$_})
    # Some module versions expose incomplete metadata. Try a read-only ARM GET on the same build.
    if((-not $generation -or -not $arch -or -not $features.Count) -and (Get-Command Invoke-AzRestMethod -ErrorAction SilentlyContinue)){
        try{
            $path='/subscriptions/'+$ctx.Subscription.Id+'/providers/Microsoft.Compute/locations/'+$Row.Region+'/publishers/'+$Item.Publisher+'/artifacttypes/vmimage/offers/'+$Item.Offer+'/skus/'+$Item.Sku+'/versions/'+$Build+'?api-version=2024-03-01'
            $response=Invoke-AzRestMethod -Path $path -Method GET -DefaultProfile $ctx -ErrorAction Stop
            if([int]$response.StatusCode -eq 200){
                $properties=($response.Content | ConvertFrom-Json).properties
                if($properties.hyperVGeneration){$generation=([string]$properties.hyperVGeneration).Trim().ToUpperInvariant()}
                if($properties.architecture){$arch=([string]$properties.architecture).Trim().ToLowerInvariant()}
                if($properties.features){$features=@($properties.features)}
            }
        }catch{Write-Verbose ('ARM metadata fallback failed: '+$_.Exception.Message)}
    }
    $info=[pscustomobject]@{Version=$Build;HyperVGeneration=$generation;Architecture=$arch;Features=$features}
    $imageMetadataCache[$key]=$info
    return $info
}
function Get-ImageRejection($Row,$Info){
    if($Info.Architecture -and $Info.Architecture -notin @('x64','amd64','x86_64')){return ('architecture '+$Info.Architecture+' is not x64')}
    if($Info.HyperVGeneration -and $Info.HyperVGeneration -notin $Row.Generations){return ('image generation '+$Info.HyperVGeneration+' is not supported by size ('+($Row.Generations -join ',')+')')}
    if($OS -eq 'Win11' -and $Info.HyperVGeneration -and $Info.HyperVGeneration -ne 'V2'){return 'Windows 11 requires Gen2'}
    $security=@($Info.Features | Where-Object Name -eq 'SecurityType' | Select-Object -ExpandProperty Value)
    if($Row.TrustedLaunchDisabled -and 'TrustedLaunch' -in $security){return 'image requires Trusted Launch but size disables it'}
    return $null
}
function Select-ExamImage($Row){
    $choices=@(Get-ExamImageChoices $Row)
    if(-not $choices.Count){throw 'No matching marketplace images found in this region.'}
    Write-Host ('Checking '+$choices.Count+' image SKU(s) for '+$Row.VMSize+' / '+$Row.Region+'; cached image data reused.')
    $compatible=@(foreach($item in $choices){
        try{
            $builds=@(Get-ExamImageBuilds $Row $item)
            if(-not $builds.Count){throw 'No concrete image builds returned'}
            $info=Get-ExamImageMetadata $Row $item ([string]$builds[0].Version)
        }catch{Write-Warning ('Image '+$item.Sku+': '+$_.Exception.Message);continue}
        $reason=Get-ImageRejection $Row $info
        if($reason){Write-Host ('Skip '+$item.Sku+' / '+$info.Version+': '+$reason) -ForegroundColor DarkYellow;continue}
        $generation=if($info.HyperVGeneration){$info.HyperVGeneration}else{'Unknown'}
        $architecture=if($info.Architecture){$info.Architecture}else{'Unknown'}
        [pscustomobject]@{Choice=$item;Info=$info;Sku=$item.Sku;Offer=$item.Offer;Generation=$generation;Architecture=$architecture;Legacy=$item.Legacy}
    })
    if(-not $compatible.Count){throw 'No compatible image for this size. See the individual image rejection reasons above.'}
    $menu=@(for($i=0;$i -lt $compatible.Count;$i++){[pscustomobject]@{ID=$i+1;SKU=$compatible[$i].Sku;Build=$compatible[$i].Info.Version;Gen=$compatible[$i].Generation;Arch=$compatible[$i].Architecture;Legacy=$compatible[$i].Legacy}})
    $menu | Format-Table -AutoSize | Out-Host
    $selected=Read-Host 'Image ID [1] (Enter=first preferred compatible image)'
    if(-not $selected){$selected='1'}
    $index=0
    if(-not [int]::TryParse($selected,[ref]$index) -or $index -lt 1 -or $index -gt $compatible.Count){throw 'Invalid image ID.'}
    $pick=$compatible[$index-1];$item=$pick.Choice;$info=$pick.Info
    if($item.Legacy){Write-Warning 'This OS release may be out of regular security support. Use a supported image if possible.';if((Read-Host 'Use this older release? [y/N]') -notmatch '^(y|yes)$'){throw 'Older release declined.'}}
    $version=[string]$info.Version
    $manual=Read-Host ('Image build ['+$version+'] (Enter=default, L=list available builds)')
    $builds=@(Get-ExamImageBuilds $Row $item)
    if($manual -match '^l$'){
        $builds | Select-Object -First 10 Version | Format-Table -AutoSize | Out-Host
        $manual=Read-Host 'Enter exact build version or Enter for default'
    }
    if($manual){
        if($manual -notin @($builds | ForEach-Object {$_.Version})){throw 'Build not found in the regional image catalog.'}
        $info=Get-ExamImageMetadata $Row $item $manual
        $version=[string]$info.Version
    }
    $reason=Get-ImageRejection $Row $info
    if($reason){throw $reason}
    if(-not $info.HyperVGeneration -or -not $info.Architecture){
        Write-Warning 'Image metadata is incomplete. The image is listed in this region, but architecture/generation compatibility is not fully confirmed. Azure will perform the final validation.'
        if((Read-Host 'Try this image despite missing metadata? [y/N]') -notmatch '^(y|yes)$'){throw 'Unverified image declined.'}
    }
    return [pscustomobject]@{Publisher=$item.Publisher;Offer=$item.Offer;Sku=$item.Sku;Version=$version;Info=$info}
}
# Network resources are owned by this invocation and kept per region, never shared across regions.
$regionAttempts=@{}
function Clear-RegionalNetwork($Entry){
    try{
        $ok=Remove-ExamAttemptResources -Group $rg -Name $VMName -Attempt $Entry.Attempt -Stem $Entry.Stem -Context $ctx -Since $Entry.Since
        if($ok){$null=$regionAttempts.Remove($Entry.Region)}
        return $ok
    }catch{Write-Warning ('Cleanup failed: '+$_.Exception.Message);return $false}
}
function Get-OrCreateExamNetwork($Entry){
    $region=$Entry.Region;$stem=$Entry.Stem;$tags=@{itarchInstallAttempt=$Entry.Attempt}
    $inventory=@(Get-AzResource -ResourceGroupName $rg -DefaultProfile $ctx -ErrorAction Stop)
    foreach($suffix in @('nsg','vnet','pip','nic')){
        $existing=@($inventory | Where-Object Name -eq ($stem+'-'+$suffix))
        foreach($resource in $existing){if(-not (Test-AttemptTag $resource $Entry.Attempt)){throw ('Resource ownership mismatch: '+$resource.Name)}}
    }
    $rule=New-AzNetworkSecurityRuleConfig -Name 'Allow-Exam-Login' -Access Allow -Protocol Tcp -Direction Inbound -Priority 300 -SourceAddressPrefix $source -SourcePortRange '*' -DestinationAddressPrefix '*' -DestinationPortRange ([string]$port)
    if($inventory.Name -contains ($stem+'-nsg')){$nsg=Get-AzNetworkSecurityGroup -Name ($stem+'-nsg') -ResourceGroupName $rg -DefaultProfile $ctx -ErrorAction Stop}
    else{$nsg=New-AzNetworkSecurityGroup -Name ($stem+'-nsg') -ResourceGroupName $rg -Location $region -SecurityRules $rule -Tag $tags -DefaultProfile $ctx -ErrorAction Stop}
    $subnet=New-AzVirtualNetworkSubnetConfig -Name 'exam-subnet' -AddressPrefix '10.20.1.0/24'
    if($inventory.Name -contains ($stem+'-vnet')){$vnet=Get-AzVirtualNetwork -Name ($stem+'-vnet') -ResourceGroupName $rg -DefaultProfile $ctx -ErrorAction Stop}
    else{$vnet=New-AzVirtualNetwork -Name ($stem+'-vnet') -ResourceGroupName $rg -Location $region -AddressPrefix '10.20.0.0/16' -Subnet $subnet -Tag $tags -DefaultProfile $ctx -ErrorAction Stop}
    if($inventory.Name -contains ($stem+'-pip')){$pip=Get-AzPublicIpAddress -Name ($stem+'-pip') -ResourceGroupName $rg -DefaultProfile $ctx -ErrorAction Stop}
    else{$pip=New-AzPublicIpAddress -Name ($stem+'-pip') -ResourceGroupName $rg -Location $region -Sku Standard -AllocationMethod Static -Tag $tags -DefaultProfile $ctx -ErrorAction Stop}
    $actualSubnet=$vnet.Subnets | Where-Object Name -eq 'exam-subnet' | Select-Object -First 1
    if(-not $actualSubnet){throw 'Expected subnet missing.'}
    if($inventory.Name -contains ($stem+'-nic')){$nic=Get-AzNetworkInterface -Name ($stem+'-nic') -ResourceGroupName $rg -DefaultProfile $ctx -ErrorAction Stop}
    else{$nic=New-AzNetworkInterface -Name ($stem+'-nic') -ResourceGroupName $rg -Location $region -SubnetId $actualSubnet.Id -PublicIpAddressId $pip.Id -NetworkSecurityGroupId $nsg.Id -Tag $tags -DefaultProfile $ctx -ErrorAction Stop}
    foreach($resource in @($nsg,$vnet,$pip,$nic)){
        if(-not (Test-AttemptTag $resource $Entry.Attempt) -or $resource.Location -ne $region -or $resource.ProvisioningState -ne 'Succeeded'){throw ('Network resource not ready or not owned: '+$resource.Name)}
    }
    if($nic.VirtualMachine.Id){throw 'NIC already attached to a VM.'}
    if($nic.NetworkSecurityGroup.Id -ne $nsg.Id -or $nic.IpConfigurations[0].Subnet.Id -ne $actualSubnet.Id -or $nic.IpConfigurations[0].PublicIpAddress.Id -ne $pip.Id){throw 'Network configuration changed. Inspect manually.'}
    $reused=@($inventory | Where-Object {$_.Name -in @(($stem+'-nsg'),($stem+'-vnet'),($stem+'-pip'),($stem+'-nic'))}).Count
    Write-Host ('Network ready in '+$region+'; existing network resources reused: '+$reused+'/4.')
    return $nic
}
# Keep the selected object in the original cached array and report each outcome.
function Set-ConfigurationResult {
    param($Row,[string]$Result)
    $Row.LastResult=$Result
    $color=switch($Result){'OK'{'Green'} 'Failed'{'Red'} 'Precheck failed'{'Yellow'} 'Unconfirmed'{'Yellow'} default{'Cyan'}}
    Write-Host ('Configuration '+$Row.ID+' / '+$Row.Region+' / '+$Row.VMSize+' : '+$Result+' (attempt '+$Row.Attempts+')') -ForegroundColor $color
}
$port=if($OS -eq 'debian12'){22}else{3389}
$cred=$null
$previousRegion=$null
while($true){
    $rows | Format-Table ID,Region,VMSize,vCPU,RAM_GB,Attempts,LastResult -AutoSize | Out-Host
    $chosen=Read-Host 'Choose configuration ID, or Enter to exit (cached region list)'
    if(-not $chosen){
        foreach($entry in @($regionAttempts.Values)){Write-Host ('Cleanup option for '+$entry.Region);$null=Clear-RegionalNetwork $entry}
        return
    }
    $chosenId=0
    if(-not [int]::TryParse($chosen.Trim(),[ref]$chosenId) -or $chosenId -lt 1 -or $chosenId -gt $rows.Count){Write-Warning 'Invalid ID. Choose again.';continue}
    # IDs are allocated consecutively; update the cached object itself.
    $row=$rows[$chosenId-1]
    if($row.VMSize -eq 'Standard_B1ls'){Write-Warning '0.5 GiB RAM: use only as a last resort; Docker builds may run out of memory.'}
    $row.Attempts++
    Set-ConfigurationResult $row 'Checking'
    $region=$row.Region
    try{
        $selectedImage=Select-ExamImage $row
        $publisher=$selectedImage.Publisher;$offer=$selectedImage.Offer;$sku=$selectedImage.Sku;$imageVersion=$selectedImage.Version;$image=$selectedImage.Info
        $imageSecurity=@($image.Features | Where-Object Name -eq 'SecurityType' | Select-Object -ExpandProperty Value)
        $trustedOnly=@($imageSecurity | Where-Object {$_ -eq 'TrustedLaunch'}).Count -gt 0
        $trustedSupported=($image.HyperVGeneration -ne 'V1' -and @($imageSecurity | Where-Object {$_ -match 'TrustedLaunch'}).Count -gt 0 -and -not $row.TrustedLaunchDisabled)
        $trustedUnknown=(-not $row.TrustedLaunchDisabled -and $image.HyperVGeneration -ne 'V1' -and -not $imageSecurity.Count)
        $requested=Read-Host ('Security type: Auto / Standard / TrustedLaunch (default '+$SecurityType+')')
        if(-not $requested){$requested=$SecurityType}
        if($requested -notin @('Auto','Standard','TrustedLaunch')){throw 'Invalid security type.'}
        $resolvedSecurity=switch($requested){'Auto'{if($trustedSupported -or ($OS -eq 'Win11' -and $trustedUnknown)){'TrustedLaunch'}else{'Standard'}} 'Standard'{'Standard'} 'TrustedLaunch'{'TrustedLaunch'}}
        if($resolvedSecurity -eq 'TrustedLaunch' -and -not $trustedSupported){
            if(-not $trustedUnknown){throw 'Trusted Launch conflicts with the image or size metadata. Choose another configuration.'}
            Write-Warning 'Trusted Launch support is not reported by the image metadata; Azure must validate it.'
            if((Read-Host 'Try Trusted Launch? [y/N]') -notmatch '^(y|yes)$'){throw 'Unverified Trusted Launch declined.'}
        }
        if($resolvedSecurity -eq 'Standard' -and $trustedOnly){throw 'This image requires Trusted Launch.'}
        if(-not (Get-Command New-AzVMConfig -ErrorAction Stop).Parameters.ContainsKey('SecurityType')){throw 'Update Az.Compute or use the Azure Portal.'}
        # Check globally for the exam name before every attempt; do not overwrite any VM.
        if(@(Get-AzVM -DefaultProfile $ctx -ErrorAction Stop | Where-Object Name -eq $VMName).Count){Set-ConfigurationResult $row 'Blocked';Write-Warning 'A VM with the exam name already exists. Inspect it before retrying.';return}
        $existingRG=Get-AzResourceGroup -DefaultProfile $ctx -ErrorAction Stop | Where-Object ResourceGroupName -eq $rg | Select-Object -First 1
    }catch{Write-Warning $_.Exception.Message; Set-ConfigurationResult $row 'Precheck failed'; Write-Host 'No resources created in this attempt. Choose another configuration.';continue}
    Write-Host ('Create '+$VMName+' / '+$row.VMSize+' / '+$region+' / '+$sku+' / '+$imageVersion+' in '+$rg+'; '+$resolvedSecurity+'; TCP '+$port+' from '+$source)
    if($resolvedSecurity -eq 'Standard'){
        Write-Warning 'Standard does not enable Trusted Launch. Subscription policy may require Trusted Launch.'
        if($OS -eq 'Win11'){Write-Warning 'Microsoft specifies Trusted Launch with vTPM for supported Windows 11 Azure VMs. Standard is an optional compatibility experiment, not a supported default.'}
    }
    $confirm=Read-Host 'Deploy VM? [Y/n] (Azure charges may apply)'
    if(-not [string]::IsNullOrWhiteSpace($confirm) -and $confirm.Trim() -notmatch '^(y|yes)$'){Set-ConfigurationResult $row 'Cancelled';continue}
    if(-not $cred){
        $admin=Read-Host 'Administrator username (default azureuser)';if(-not $admin){$admin='azureuser'}
        do {$secret=Read-Host 'Administrator password (12+ chars; upper/lower/digits sufficient, special character optional)' -AsSecureString
            if($secret.Length -lt 12){Write-Warning 'Password must be at least 12 characters.'}
        }while($secret.Length -lt 12)
        $cred=[PSCredential]::new($admin,$secret)
    }else{
        if((Read-Host ('Reuse previous credentials for '+$admin+'? [Y/n]')) -match '^(n|no)$'){
            $cred=$null;Set-ConfigurationResult $row 'Cancelled';Write-Host 'Select a configuration again to enter new credentials.';continue
        }
    }
    if($previousRegion -and $previousRegion -ne $region -and $regionAttempts.ContainsKey($previousRegion)){
        Write-Warning ('Changing region; old network resources in '+$previousRegion+' may consume IP quota. Cleanup is optional.')
        $null=Clear-RegionalNetwork $regionAttempts[$previousRegion]
    }
    Set-ConfigurationResult $row 'Deploying'
    $previousRegion=$region
    if(-not $regionAttempts.ContainsKey($region)){
        $attemptId=[guid]::NewGuid().ToString('N')
        $regionAttempts[$region]=[pscustomobject]@{Region=$region;Attempt=$attemptId;Stem=($VMName+'-'+$attemptId.Substring(0,12));Since=[datetime]::UtcNow}
    }
    $entry=$regionAttempts[$region];$attemptId=$entry.Attempt;$stem=$entry.Stem;$since=$entry.Since
    $tags=@{itarchInstallAttempt=$attemptId}
    $createError=$null;$vmRequested=$false;$rgReady=$false;$networkComplete=$false;$deployJob=$null;$jobReceived=$false;$clock=[Diagnostics.Stopwatch]::StartNew()
    try{
        if(-not $existingRG){$null=New-AzResourceGroup -Name $rg -Location $region -DefaultProfile $ctx -ErrorAction Stop}
        $rgReady=$true
        $nic=Get-OrCreateExamNetwork $entry
        $networkComplete=$true
        $config=New-AzVMConfig -VMName $VMName -VMSize $row.VMSize -SecurityType $resolvedSecurity -Tags $tags
        if($OS -eq 'debian12'){$config=Set-AzVMOperatingSystem -VM $config -Linux -ComputerName $VMName -Credential $cred}
        else{$config=Set-AzVMOperatingSystem -VM $config -Windows -ComputerName $VMName -Credential $cred -ProvisionVMAgent -EnableAutoUpdate}
        if($resolvedSecurity -eq 'TrustedLaunch'){$config=Set-AzVMUefi -VM $config -EnableVtpm $true -EnableSecureBoot $true}
        $config=Set-AzVMSourceImage -VM $config -PublisherName $publisher -Offer $offer -Skus $sku -Version $imageVersion
        $config=Set-AzVMOSDisk -VM $config -Name ($stem+'-osdisk') -CreateOption FromImage -StorageAccountType Standard_LRS
        if((Get-Command Add-AzVMNetworkInterface).Parameters.ContainsKey('DeleteOption')){
            $config=Add-AzVMNetworkInterface -VM $config -Id $nic.Id -DeleteOption Detach
        }else{$config=Add-AzVMNetworkInterface -VM $config -Id $nic.Id}
        if(-not (Get-Command New-AzVM).Parameters.ContainsKey('AsJob')){throw 'This Az.Compute version does not support -AsJob. Update the module or use the Azure Portal.'}
        # Show connection details as soon as the static IP has been allocated.
        try{
            $initialIp=(Get-AzPublicIpAddress -ResourceGroupName $rg -Name ($stem+'-pip') -DefaultProfile $ctx -ErrorAction Stop).IpAddress
            if($initialIp){Write-Host ('Allocated IP: '+$initialIp+' | TCP port: '+$port+' | user: '+$admin) -ForegroundColor Cyan}
        }catch{Write-Warning 'Initial public IP lookup failed; will retry during deployment.'}
        $vmRequested=$true
        $clock.Restart()
        Write-Host 'Starting VM deployment in an Azure PowerShell job...' -ForegroundColor Cyan
        $deployJob=New-AzVM -ResourceGroupName $rg -Location $region -VM $config -DefaultProfile $ctx -AsJob -ErrorAction Stop
        if(-not $deployJob){throw 'Azure PowerShell returned no deployment job; inspect Azure state.'}
    }catch{$createError=$_;Write-Warning ('Deployment command reported an error: '+$_.Exception.Message)}
    # Poll Azure independently of the asynchronous command. The timeout only limits
    # monitoring; it never cancels an Azure operation or authorizes cleanup.
    $state=$null;$address=$null;$remoteAnnounced=$false;$runningAnnounced=$false;$jobActive=$false
    $rejected=(Test-KnownRejection $createError) -or ($null -ne $createError -and $networkComplete -and -not $vmRequested)
    if(-not $rgReady -and $rejected){
        Set-ConfigurationResult $row 'Failed';$null=$regionAttempts.Remove($region)
        Write-Host 'FAILED - resource group creation was rejected. No VM/network creation attempted.' -ForegroundColor Red
        if((Read-Host 'Try another configuration from the existing list? [Y/n]') -match '^(n|no)$'){return}
        continue
    }
    if($rgReady){
        # Ten minutes for an active Azure job, otherwise retain the earlier short check.
        $monitorSeconds=if($deployJob){600}else{60}
        if(-not $deployJob){$clock.Restart()}
        do{
            $jobState=if($deployJob){[string]$deployJob.State}else{'Not started'}
            $jobActive=($deployJob -and $jobState -notin @('Completed','Failed','Stopped'))
            if($deployJob -and -not $jobActive -and -not $jobReceived){
                $jobReceived=$true
                try{$null=Receive-Job -Job $deployJob -ErrorAction Stop}
                catch{$createError=$_;Write-Warning ('Deployment job reported: '+$_.Exception.Message);$rejected=(Test-KnownRejection $createError)}
                # A failed job with no explicit rejection can still have submitted the request.
                try{Remove-Job -Job $deployJob -ErrorAction Stop}catch{Write-Warning 'Completed job could not be removed from the local job list.'}
                $deployJob=$null
            }
            $state=Get-ExamVmState -Group $rg -Name $VMName -Context $ctx
            Write-Host ('['+$clock.Elapsed.ToString('mm\:ss')+'] Job: '+$jobState+' | '+$state.Detail)
            if($state.VM -and -not (Test-AttemptTag $state.VM $attemptId)){
                Set-ConfigurationResult $row 'Blocked';Write-Warning 'VM ownership does not match this attempt. No cleanup or retry.';return
            }
            if($state.VM -and $state.State -ne 'Failed'){
                try{$address=(Get-AzPublicIpAddress -ResourceGroupName $rg -Name ($stem+'-pip') -DefaultProfile $ctx -ErrorAction Stop).IpAddress}catch{Write-Warning 'Public IP lookup failed.';$address=$null}
                if($address -and $state.PowerRunning){
                    if(-not $runningAnnounced){
                        $runningAnnounced=$true
                        Write-Host ('VM is running. Try remote connection now: '+$address+' | TCP '+$port+' | user: '+$admin) -ForegroundColor Cyan
                    }
                    if(-not $remoteAnnounced){
                        if(Test-ExamTcpPort $address $port){
                            $remoteAnnounced=$true
                            Write-Host ('TCP '+$port+' is reachable. You can connect now; Azure may still be finalizing deployment.') -ForegroundColor Cyan
                        }else{Write-Host ('TCP '+$port+' is not yet reachable from this terminal. You may try from your local PC.') -ForegroundColor Yellow}
                    }
                }
            }
            # Authoritative success can arrive before the cmdlet job finishes.
            if($state.State -eq 'Running' -and $address){break}
            # Never delete or retry while the job is active, even if a failed status is seen.
            if(-not $jobActive -and ($state.State -eq 'Failed' -or ($state.State -eq 'Absent' -and $rejected))){break}
            if($clock.Elapsed.TotalSeconds -ge $monitorSeconds){break}
            Start-Sleep -Seconds 10
        }while($true)
    }
    if($state -and $state.State -eq 'Running' -and $address){
        Set-ConfigurationResult $row 'OK'
        Write-Host 'OK - VM successfully deployed and running.' -ForegroundColor Green
        Write-Host ('VM: '+$VMName+' | RG: '+$rg+' | IP: '+$address+' | TCP port: '+$port+' | user: '+$admin)
        if(-not $remoteAnnounced){Write-Warning 'TCP reachability has not been confirmed from this terminal. Verify SSH/RDP from your local PC.'}
        if($deployJob){Write-Host ('Azure reports success; the local cmdlet job may finish later (job ID '+$deployJob.Id+'). Do not stop or resubmit it.')}
        Write-Host 'Verify VM name, image, status and NSG. Connect remotely and submit the exam evidence.'
        if($source -eq '*'){Write-Warning 'Restrict the NSG source to your own public IP if required.'}
        foreach($oldRegion in @($regionAttempts.Keys | Where-Object {$_ -ne $region})){
            Write-Warning ('Previous-region resources may still exist: '+$oldRegion+' / '+$regionAttempts[$oldRegion].Stem+'. Inspect them in the portal to avoid unnecessary quota use and charges.')
        }
        return
    }
    # A timeout, an inaccessible state or a still-running deployment is NOT proof of failure.
    $definiteFailure=(-not $jobActive -and $state -and ($state.State -eq 'Failed' -or ($state.State -eq 'Absent' -and $rejected)))
    if(-not $definiteFailure){
        Set-ConfigurationResult $row 'Unconfirmed'
        Write-Warning 'Deployment success cannot be confirmed. No OK message. No automatic cleanup or repeat deployment while Azure state is uncertain.'
        Write-Host ('Inspect Azure Portal: resource group '+$rg+' / attempt '+$attemptId)
        Write-Host 'If the VM exists and is still provisioning or is stopped, check its state or start it. Do not create a second VM.'
        return
    }
    Set-ConfigurationResult $row 'Failed'
    Write-Host 'FAILED - Azure rejected the deployment or confirmed failed provisioning.' -ForegroundColor Red
    Write-Host 'Keeping regional network resources for a retry. Only failed compute resources need cleanup.'
    try{$cleaned=Remove-ExamAttemptResources -Group $rg -Name $VMName -Attempt $attemptId -Stem $stem -Context $ctx -Since $since -KeepNetwork}catch{$cleaned=$false;Write-Warning ('Cleanup could not be completed: '+$_.Exception.Message)}
    if(-not $cleaned){Write-Warning 'Failed compute resources may remain. Inspect them before retrying.';return}
    if((Read-Host 'Try another configuration from the existing list? [Y/n]') -match '^(n|no)$'){
        foreach($item in @($regionAttempts.Values)){Write-Host ('Cleanup option for '+$item.Region);$null=Clear-RegionalNetwork $item}
        return
    }
    # The next iteration rechecks VM name and group, but not all regional SKU data.
}
