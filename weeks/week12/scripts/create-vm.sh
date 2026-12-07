#!/bin/bash
# Exam installer v0.6.1: size selection and controlled retries; original az vm create retained.
EXAM_VM=""; EXAM_OS=""; EXAM_SIZE=""
while [ "$#" -gt 0 ]; do
  if [[ "$1" == --help || "$1" == -h ]]; then echo "Usage: ./create-vm.sh [--vm-name NAME] [--os Win11|winsrv2025|debian12] [--size Standard_...]"; exit 0; fi
  if [ "$#" -lt 2 ] || [[ "$2" == --* ]]; then echo "Missing option value"; exit 1; fi
  case "$1" in
    --vm-name) EXAM_VM="${2:-}"; shift 2;;
    --os) EXAM_OS="${2:-}"; shift 2;;
    --size) EXAM_SIZE="${2:-}"; shift 2;;
    *) echo "Unknown option: $1"; exit 1;;
  esac
done
if [ -n "$EXAM_VM" ] && [[ ! "$EXAM_VM" =~ ^[a-z][a-z0-9-]{0,13}[a-z0-9]$ ]]; then echo "Invalid exam VM name"; exit 1; fi


echo "=========================================================="
echo "🔐 Azure előfizetés ellenőrzése..."
echo "=========================================================="

SUBSCRIPTION_ID=$(az account list --query "[?name=='Azure for Students' && state=='Enabled'].id" -o tsv | head -n 1)

if [ -z "$SUBSCRIPTION_ID" ]; then
    echo "❌ Nem vagy belépve, vagy nincs aktív előfizetésed!"
    echo "👉 Ellenőrizd az Azure for Students előfizetést (az account list), szükség esetén az login."
    exit 1
fi

az account set --subscription "$SUBSCRIPTION_ID" || exit 1
echo "✅ Sikeresen csatlakozva az előfizetéshez!"
echo "----------------------------------------------------------"

# 1. RÉGIÓK LEKÉRÉSE ÉS LISTÁZÁSA SORSZÁMMAL
echo "🔎 Elérhető régiók betöltése..."
mapfile -t REGIONS_ARRAY < <(az account list-locations --query "[*].name" -o tsv | head -n 10)

if [ "${#REGIONS_ARRAY[@]}" -eq 0 ]; then echo "Nem sikerült régiókat lekérni."; exit 1; fi
choose_region() {
    echo "📍 Válassz egy régiót a listából:"
    for i in "${!REGIONS_ARRAY[@]}"; do
        echo "$((i+1))) ${REGIONS_ARRAY[$i]}"
    done
    while true; do
        read -r -p "Régió száma (1-${#REGIONS_ARRAY[@]}): " REGION_NUM || return 1
        if [[ "$REGION_NUM" =~ ^[0-9]{1,2}$ ]] && (( 10#$REGION_NUM >= 1 && 10#$REGION_NUM <= ${#REGIONS_ARRAY[@]} )); then
            REGION="${REGIONS_ARRAY[$((10#$REGION_NUM-1))]}"
            return 0
        fi
        echo "Érvénytelen szám!"
    done
}
choose_region || exit 1

# 2. OPERÁCIÓS RENDSZER KIVÁLASZTÁSA
echo "----------------------------------------------------------"
echo "🖥️ Választható operációs rendszerek:"
echo "1) Windows 11 Pro"
echo "2) Windows Server 2025"
echo "3) Debian 12"
echo "----------------------------------------------------------"
case "$EXAM_OS" in
  debian12) OS_CHOICE=3;; Win11) OS_CHOICE=1;; winsrv2025) OS_CHOICE=2;;
  '') read -p "✍️ Válassz egy számot (1-3): " OS_CHOICE;;
  *) echo "Invalid OS"; exit 1;;
esac

SIZE=""
PORT=3389
OS_TYPE="Windows"
TRY_FALLBACK=false

case $OS_CHOICE in
    1)
        IMAGE="MicrosoftWindowsDesktop:windows-11:win11-25h2-pro:latest"
        TRY_FALLBACK=true
        ;;
    2)
        IMAGE="MicrosoftWindowsServer:WindowsServer:2025-Datacenter-Azure-Edition:latest"
        ;;
    3)
        IMAGE="Debian:debian-12:12-gen2:latest"
        OS_TYPE="Linux"
        PORT=22
        ;;
    *)
        echo "❌ Érvénytelen választás."
        exit 1
        ;;
esac

# Only the agreed size list; Azure makes the final capacity/compatibility decision.
if [ "$OS_TYPE" = Linux ]; then
    SIZES=(Standard_B2ats_v2 Standard_B1s Standard_B1ls)
    SIZE_DETAILS=("2 vCPU / 1 GiB" "1 vCPU / 1 GiB" "1 vCPU / 0.5 GiB - csak végső esetben")
else
    SIZES=(Standard_B2ms Standard_B2s Standard_D2s_v5 Standard_D2ds_v5)
    SIZE_DETAILS=("2 vCPU / 8 GiB" "2 vCPU / 4 GiB" "2 vCPU / 8 GiB" "2 vCPU / 8 GiB")
fi
choose_size() {
    echo "VM-méret (a régió és előfizetés korlátozhatja):"
    for i in "${!SIZES[@]}"; do echo "$((i+1))) ${SIZES[$i]} - ${SIZE_DETAILS[$i]}"; done
    while true; do
        read -r -p "Méret száma [1]: " SIZE_NUM || return 1
        SIZE_NUM=${SIZE_NUM:-1}
        if [[ "$SIZE_NUM" =~ ^[1-4]$ ]] && (( SIZE_NUM <= ${#SIZES[@]} )); then
            SIZE="${SIZES[$((SIZE_NUM-1))]}"; return 0
        fi
        echo "Érvénytelen választás."
    done
}
if [ -n "$EXAM_SIZE" ]; then
    for candidate in "${SIZES[@]}"; do
        if [ "$candidate" = "$EXAM_SIZE" ]; then SIZE="$candidate"; break; fi
    done
    if [ -z "$SIZE" ]; then echo "Nem engedélyezett VM-méret ehhez az OS-hez: $EXAM_SIZE"; exit 1; fi
else
    choose_size || exit 1
fi
if [ "$SIZE" = Standard_B1ls ]; then echo "FIGYELEM: 0.5 GiB RAM; Docker build esetén kevés lehet."; fi

# 3. FELHASZNÁLÓNÉV BEÁLLÍTÁSA (FIXED)
ADMIN_USER="azureuser"

# 4. JELSZÓ ELLENŐRZŐ CIKLUS (VALIDÁLÁS)
echo "----------------------------------------------------------"
echo "👤 Felhasználónév automatikusan beállítva: $ADMIN_USER"
echo "----------------------------------------------------------"

while true; do
    echo "🔐 Adj meg egy erős jelszót a virtuális géphez!"
    echo "⚠️ (Követelmény: min. 12 karakter, tartalmazzon kisbetűt, nagybetűt, számot és speciális karaktert!)"
    read -r -s -p "👉 Jelszó: " ADMIN_PASSWORD || exit 1
    echo ""
    read -r -s -p "👉 Jelszó még egyszer (megerősítés): " ADMIN_PASSWORD_CONFIRM || exit 1
    echo ""

    # Ellenőrizzük, hogy a két jelszó egyezik-e
    if [ "$ADMIN_PASSWORD" != "$ADMIN_PASSWORD_CONFIRM" ]; then
        echo "❌ A két jelszó nem egyezik meg! Próbáld újra."
        echo "----------------------------------------------------------"
        continue
    fi

    # Azure jelszó-komplexitás ellenőrzése RegEx segítségével
    if [[ ${#ADMIN_PASSWORD} -ge 12 && "$ADMIN_PASSWORD" =~ [A-Z] && "$ADMIN_PASSWORD" =~ [a-z] && "$ADMIN_PASSWORD" =~ [0-9] && "$ADMIN_PASSWORD" =~ [^A-Za-z0-9] ]]; then
        echo "✅ Jelszó elfogadva (megfelel a komplexitási szabályoknak)."
        break
    else
        echo "❌ A jelszó TÚL GYENGE! Nem felel meg az Azure követelményeinek."
        echo "👉 Használj egyedi, erős jelszót."
        echo "----------------------------------------------------------"
    fi
done

# IDŐBÉLYEGEK ÉS RÖVIDÍTETT NEVEK (Windows 15 karakteres limit miatt)
TIMESTAMP=$(date +%s)
SHORT_ID=$(date +%M%S)

RG_NAME="Kurzus-RG-${TIMESTAMP}"
VM_NAME="VM-Win${SHORT_ID}"

if [ "$OS_TYPE" == "Linux" ]; then
    VM_NAME="VM-Lin${SHORT_ID}"
fi

if [ -n "$EXAM_VM" ]; then VM_NAME="$EXAM_VM"; fi
# Unique new group for the first attempt and for every region change. No automatic deletion.
GROUP_SEQ=0
new_group() {
    GROUP_SEQ=$((GROUP_SEQ+1))
    RG_NAME="Kurzus-RG-${TIMESTAMP}-$$-${GROUP_SEQ}"
    echo "🏗️ Erőforráscsoport: $RG_NAME ($REGION)"
    az group create --name "$RG_NAME" --location "$REGION" -o table
}
# Do not create a second VM with the same name if an existing deployment was left behind.
check_vm_absent() {
    local found
    found=$(az vm list --query "[?name=='$VM_NAME'].id" -o tsv) || {
        echo "A meglévő VM-ek állapota nem ellenőrizhető; a telepítés leáll."; return 1;
    }
    if [ -n "$found" ]; then
        echo "Már van ilyen nevű VM. Ellenőrizd a portálon; nem indítok új telepítést."; return 1
    fi
}
check_vm_absent || exit 1
new_group || exit 1
WIN11_FAILURES=0
while true; do
    echo "🚀 Telepítés: $VM_NAME | $REGION | $SIZE | $IMAGE"
    az vm create \
      --resource-group "$RG_NAME" \
      --name "$VM_NAME" \
      --image "$IMAGE" \
      --size "$SIZE" \
      --location "$REGION" \
      --admin-username "$ADMIN_USER" \
      --admin-password "$ADMIN_PASSWORD" \
      --public-ip-sku Standard \
      -o table
    RESULT=$?
    if [ "$RESULT" -eq 0 ]; then break; fi
    if [ "$TRY_FALLBACK" = true ]; then WIN11_FAILURES=$((WIN11_FAILURES+1)); fi
    echo "❌ Sikertelen telepítési parancs. Ellenőrizd a portálon a megmaradt erőforrásokat: $RG_NAME"
    # No retry if a VM exists or the API cannot confirm absence.
    check_vm_absent || exit 1
    # A previous attempt can leave network resources behind; reuse the current group in the same region.
    echo "1) Másik VM-méret ugyanebben a régióban"
    echo "2) Másik régió (új erőforráscsoport)"
    if [ "$TRY_FALLBACK" = true ] && [ "$WIN11_FAILURES" -ge 2 ]; then
        echo "3) Windows Server 2025 kipróbálása"
    fi
    echo "0) Kilépés"
    while true; do
        read -r -p "Választás [0]: " RETRY || exit 1
        case "${RETRY:-0}" in
            1) choose_size || exit 1; break;;
            2) choose_region || exit 1; choose_size || exit 1;
               echo "Az előző erőforráscsoport megmarad: $RG_NAME. Ellenőrizd és töröld a felesleges erőforrásokat a kvóta miatt."
               new_group || exit 1; break;;
            3) if [ "$TRY_FALLBACK" = true ] && [ "$WIN11_FAILURES" -ge 2 ]; then
                   IMAGE="MicrosoftWindowsServer:WindowsServer:2025-Datacenter-Azure-Edition:latest"
                   TRY_FALLBACK=false; echo "Windows Server 2025 fallback kiválasztva."; break
               fi; echo "Előbb próbálj másik méretet vagy régiót Windows 11-gyel.";;
            0) exit 1;;
            *) echo "Érvénytelen választás.";;
        esac
    done
    check_vm_absent || exit 1
done

if [ "$RESULT" -eq 0 ]; then
    echo "🏗️ 3/3: Tűzfal kapujának megnyitása a csatlakozáshoz (Port: $PORT)..."
    az vm open-port --resource-group "$RG_NAME" --name "$VM_NAME" --port "$PORT" --priority 1001 -o table || exit 1
    STATE=$(az vm get-instance-view -g "$RG_NAME" -n "$VM_NAME" --query "instanceView.statuses[?starts_with(code, 'PowerState/')].code | [0]" -o tsv) || exit 1
    IP_ADDR=$(az vm list-ip-addresses -g "$RG_NAME" -n "$VM_NAME" --query "[0].virtualMachine.network.publicIpAddresses[0].ipAddress" -o tsv) || exit 1
    if [ "$STATE" != "PowerState/running" ] || [ -z "$IP_ADDR" ]; then echo "VM még nem igazoltan fut / nincs publikus IP. Ellenőrizd a portálon."; exit 1; fi

    echo "=========================================================="
    echo "🎉 SIKERES TELEPÍTÉS ÉS TŰZFALNYITÁS!"
    echo "Image: $IMAGE"
    echo "VM-méret: $SIZE"
    echo "----------------------------------------------------------"
    echo "🌐 Nyilvános IP cím a csatlakozáshoz:"
    echo "$IP_ADDR"
    echo "----------------------------------------------------------"
    if [ "$OS_TYPE" == "Windows" ]; then
        echo "💻 Csatlakozás: Használj Távoli Asztal (RDP) klienst!"
        echo "   Számítógép: $IP_ADDR"
        echo "   Felhasználónév: $ADMIN_USER"
    else
        echo "🐧 Csatlakozás terminálból: ssh ${ADMIN_USER}@${IP_ADDR}"
    fi
    echo ""
    echo "⚠️ TÖRLÉSI PARANCS ÓRA VÉGÉN:"
    echo "   az group delete --name $RG_NAME --yes --no-wait"
    echo "=========================================================="
else
    echo "❌ A telepítés sikertelen. Ellenőrizd a portálon a megmaradt erőforrásokat."
    exit 1
fi
