#!/usr/bin/env bash
# Kurulum araç imajını (toolkit) alır ve install dizinine çıkarır.
# Registry girişi ve prepare-installation.sh önceden tamamlanmış olmalıdır.
#
#   ./bootstrap.sh                               referans: bu dizindeki mapping.yaml → images.toolkit
#   ./bootstrap.sh <referans> <install-dizini>   ilk kurulum veya açık referans
set -euo pipefail

usage() {
    cat >&2 <<'HELP'
Kullanım:
  ./bootstrap.sh
      Toolkit referansını bu dizindeki mapping.yaml dosyasının images.toolkit girdisinden
      (target, yoksa source; tag; varsa digest) okur ve bu dizine çıkarır.
  ./bootstrap.sh <registry/repository:version[@sha256:digest]> <install-dizini>
      Verilen referansı verilen dizine çıkarır (ilk kurulum, mapping.yaml henüz yokken).
HELP
}

# mapping.yaml → images.toolkit alanlarını "anahtar=değer" satırları olarak yazar.
# Yalnız blok YAML (deploy.sh'in yazdığı biçim) desteklenir; ek bağımlılık gerektirmez.
read_toolkit_entry() {
    awk '
        function clean(v) {
            sub(/[ \t]+#.*$/, "", v); sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
            if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2)
            return v
        }
        /^[ \t]*(#.*)?$/ { next }
        {
            match($0, /^ */); indent = RLENGTH; line = substr($0, indent + 1)
            if (indent == 0) { in_images = (line ~ /^images:[ \t]*(#.*)?$/); in_toolkit = 0; child = -1; next }
            if (!in_images) next
            if (child < 0) child = indent
            if (indent == child) { in_toolkit = (line ~ /^toolkit:[ \t]*(#.*)?$/); next }
            if (in_toolkit && indent > child && line ~ /^(source|target|tag|digest):/) {
                key = line; sub(/:.*/, "", key)
                value = line; sub(/^[^:]*:/, "", value)
                print key "=" clean(value)
            }
        }
    ' "$1"
}

reference_from_mapping() {
    local mapping="$1" key value source="" target="" tag="" digest=""
    [ -f "$mapping" ] || {
        echo "Hata: $mapping yok. İlk kurulumda referansı ve dizini açıkça verin:" >&2
        echo "  ./bootstrap.sh '<registry>/datarul/setup-tui:<version>@sha256:<digest>' <install-dizini>" >&2
        exit 2
    }
    while IFS='=' read -r key value; do
        case "$key" in
            source) source="$value" ;;
            target) target="$value" ;;
            tag) tag="$value" ;;
            digest) digest="$value" ;;
        esac
    done < <(read_toolkit_entry "$mapping")
    local repository="${target:-$source}"
    if [ -z "$repository" ] || [ -z "$tag" ]; then
        echo "Hata: $mapping içinde images.toolkit girdisi (source/target ve tag) bulunamadı." >&2
        exit 2
    fi
    case "$repository" in
        *://*|*@*|*' '*) echo "Hata: images.toolkit repository adresi geçersiz: $repository" >&2; exit 2 ;;
    esac
    [[ "$tag" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ ]] || {
        echo "Hata: images.toolkit tag değeri geçersiz: $tag" >&2
        exit 2
    }
    if [ -n "$digest" ] && ! [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
        echo "Hata: images.toolkit digest değeri geçersiz: $digest" >&2
        exit 2
    fi
    printf '%s:%s%s\n' "$repository" "$tag" "${digest:+@$digest}"
}

# İçeriği değişmeyen referansın yerelde aranacak hali: digest varsa repository@digest (tag'e bakılmaz),
# yoksa sürüm (X.Y.Z…) ya da sha-<commit> tag'i. Kanal (latest, dev) ve tag'siz referansta 1 döner:
# yereldeki imaj eski olabilir, her zaman pull edilir.
fixed_local_reference() {
    local reference="$1" name tag
    name="${reference##*/}"
    if [[ "$reference" == *@* ]]; then
        # Registry port'undaki ':' tag değildir; tag yalnız son bölümde aranır.
        name="${name%%@*}"
        printf '%s%s@%s\n' "${reference%"${reference##*/}"}" "${name%%:*}" "${reference#*@}"
        return 0
    fi
    [[ "$name" == *:* ]] || return 1
    tag="${name#*:}"
    [[ "$tag" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+([._-].*)?$ || "$tag" =~ ^sha-[0-9a-f]{7,40}$ ]] || return 1
    printf '%s\n' "$reference"
}

case "$#" in
    0)
        destination="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
        image="$(reference_from_mapping "$destination/mapping.yaml")"
        echo "Toolkit referansı (mapping.yaml): $image"
        ;;
    2)
        image="$1"
        destination="$(cd "$2" && pwd -P)"
        ;;
    *)
        usage
        exit 2
        ;;
esac

command -v docker >/dev/null 2>&1 || { echo 'Hata: Docker gerekli.' >&2; exit 2; }
image_id=""
if local_reference="$(fixed_local_reference "$image")"; then
    image_id="$(docker image inspect --format '{{.Id}}' "$local_reference" 2>/dev/null)" || image_id=""
fi
if [ -n "$image_id" ]; then
    echo "Yerel imaj kullanılıyor, indirme atlandı: $local_reference"
else
    docker pull "$image"
    image_id="$(docker image inspect --format '{{.Id}}' "$image")"
fi
# Export çağıranın UID'siyle ve install dizininin ortak grubuyla çalışır.
docker run --rm --pull=never --network none \
    --user "$(id -u):$(id -g)" --group-add "$(stat -c '%g' "$destination")" \
    -e HOME=/tmp -e "DATARUL_TOOLKIT_IMAGE_ID=$image_id" -e "DATARUL_TOOLKIT_REFERENCE=$image" \
    -e "DATARUL_HOST_INSTALL_DIR=$destination" \
    -v "$destination:/workdir" "$image_id" export
