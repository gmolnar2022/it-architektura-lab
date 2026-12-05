'use strict';
// Read-only evidence commands. They are intentionally shown only in the completion phase.
function commands(s,id){
 const m=s.marker, name=s.vmName;
 const local=`Write-Host '${m}'\nGet-Date -Format o`;
 const vm=`$vm = Get-AzVM | Where-Object Name -eq '${name}'\n$vm | Select-Object Name, ResourceGroupName, Location
Get-AzVM -ResourceGroupName $vm.ResourceGroupName -Name $vm.Name -Status | Select-Object -ExpandProperty Statuses | Select-Object Code, DisplayStatus\n$vm.StorageProfile.ImageReference | Select-Object Publisher, Offer, Sku`;
 const guest=`echo '${m}'\nhostname\ndate -Iseconds\nip -br -4 addr`;
 const nic=`$vm = Get-AzVM | Where-Object Name -eq '${name}'\n$nic = Get-AzNetworkInterface -ResourceId $vm.NetworkProfile.NetworkInterfaces[0].Id\n$nic | Select-Object Name, @{n='PrivateIP';e={$_.IpConfigurations[0].PrivateIpAddress}}\n$nic.NetworkSecurityGroup.Id`;
 // ResourceId support varies across Az.Network versions: use explicit resource name/group.
 const safeNic=nic.replace('$nic = Get-AzNetworkInterface -ResourceId $vm.NetworkProfile.NetworkInterfaces[0].Id',"$nicId = $vm.NetworkProfile.NetworkInterfaces[0].Id -split '/'\n$nic = Get-AzNetworkInterface -ResourceGroupName $nicId[4] -Name $nicId[-1]");
 const packs={vm:[{id:'azure',title:'Helyi PowerShell – Azure',code:`${local}\n${vm}`}],nsg:[{id:'azure',title:'Helyi PowerShell – Azure NSG',code:`${local}\n${safeNic}\n$nsgId = $nic.NetworkSecurityGroup.Id -split '/'\n$nsg = Get-AzNetworkSecurityGroup -ResourceGroupName $nsgId[4] -Name $nsgId[-1]\n$nsg.SecurityRules | Select-Object Name,Direction,Access,Protocol,SourceAddressPrefix,DestinationPortRange,Priority | Format-List`}],web:[{id:'ssh',title:'SSH – a Debian VM-en',code:`${guest}\ncurl -i --max-time 10 http://127.0.0.1:8080/`},{id:'azure',title:'Helyi PowerShell – külső HTTP-teszt',code:`${local}\n${safeNic}\n$pipId = $nic.IpConfigurations[0].PublicIpAddress.Id -split '/'\n$pip = Get-AzPublicIpAddress -ResourceGroupName $pipId[4] -Name $pipId[-1]\n$url = 'http://' + $pip.IpAddress + ':8080/'\n$url\n$r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 10\n$r.StatusCode\n$r.Content`}]};
 return packs[id]||[];
}
const photoGuide={vm:'Azure Portal Overview: bejelentkezett felhasználó, VM neve, OS, futó állapot. A helyi PowerShell kimenete is lefotózható.',nsg:'Azure Portal: felhasználó, NSG neve és a mentett TCP/8080 szabály minden lényeges mezője.',web:'SSH-terminál: vizsgaazonosító, gépnév, IP és HTTP-válasz. Saját böngésző: teljes URL és az egyedi azonosítót tartalmazó oldal.'};
module.exports={commands,photoGuide};
