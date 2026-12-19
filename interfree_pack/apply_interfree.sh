#!/usr/bin/env bash
# Uso desde la raiz del fork: [CLIENT_UUID=xxxxxxxx-...] bash interfree_pack/apply_interfree.sh
set -euo pipefail
PACK="$(cd "$(dirname "$0")" && pwd)"
APP="V2rayNG/app"; SRC="$APP/src/main"; APPID="com.interfree.vpn"
BAKED="${CLIENT_UUID:-}"
if [ -n "$BAKED" ] && ! [[ "$BAKED" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
  echo "CLIENT_UUID invalido"; exit 1
fi
TEMPLATE_B64="$(python3 -c 'import base64,sys;print(base64.b64encode(open(sys.argv[1],"rb").read()).decode())' "$PACK/config_template.json")"

cp -r "$PACK/res/"* "$SRC/res/"
find "$SRC/res" -name 'ic_launcher*.webp' -delete
find "$SRC/res" -name 'strings.xml' -path '*values*' -exec sed -i 's|<string name="app_name">[^<]*</string>|<string name="app_name">INTERFREE VPN</string>|' {} +

for f in "$APP/build.gradle.kts" "$APP/build.gradle"; do
  [ -f "$f" ] && sed -i "s|applicationId *=* *\"com.v2ray.ang\"|applicationId = \"$APPID\"|" "$f" || true
done

find_pkg() {
  local f
  f="$(grep -rl --include='*.kt' "object $1" "$SRC/java" | head -1)"
  [ -n "$f" ] || { echo "No encontre $1"; exit 1; }
  echo "$(grep -m1 '^package ' "$f" | sed 's/package //').$1"
}
ANG="$(find_pkg AngConfigManager)"
MMKV="$(find_pkg MmkvManager)"
MAIN="$(find "$SRC/java" -name MainActivity.kt | head -1)"
[ -n "$MAIN" ] || { echo "No encontre MainActivity.kt"; exit 1; }

mkdir -p "$SRC/java/com/v2ray/ang"
cat > "$SRC/java/com/v2ray/ang/InterfreeBootstrap.kt" <<EOK
package com.v2ray.ang

import android.app.Activity
import android.app.AlertDialog
import android.text.InputType
import android.util.Base64
import android.widget.EditText
import android.widget.Toast
import com.tencent.mmkv.MMKV
import $ANG
import $MMKV

object InterfreeBootstrap {
    private const val TEMPLATE = "$TEMPLATE_B64"
    private const val BAKED_UUID = "$BAKED"
    private val UUID_RE = Regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")

    fun run(activity: Activity) {
        val kv = MMKV.mmkvWithID("interfree_boot", MMKV.MULTI_PROCESS_MODE)
        if (kv.decodeBool("seeded_v2", false)) return
        if (BAKED_UUID.isNotEmpty()) apply(kv, BAKED_UUID) else ask(activity, kv)
    }

    private fun ask(activity: Activity, kv: MMKV) {
        val input = EditText(activity).apply {
            hint = "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
            inputType = InputType.TYPE_CLASS_TEXT
        }
        AlertDialog.Builder(activity)
            .setTitle("INTERFREE VPN")
            .setMessage("Ingresa tu codigo de cliente")
            .setView(input)
            .setCancelable(false)
            .setPositiveButton("Activar") { _, _ ->
                val code = input.text.toString().trim()
                if (UUID_RE.matches(code)) {
                    apply(kv, code.lowercase())
                    Toast.makeText(activity, "Listo, ya puedes conectar", Toast.LENGTH_LONG).show()
                } else {
                    Toast.makeText(activity, "Codigo invalido", Toast.LENGTH_LONG).show()
                    ask(activity, kv)
                }
            }
            .show()
    }

    private fun apply(kv: MMKV, uuid: String) {
        val json = String(Base64.decode(TEMPLATE, Base64.NO_WRAP), Charsets.UTF_8).replace("__UUID__", uuid)
        val link = "vmess://" + Base64.encodeToString(json.toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
        val imported = AngConfigManager.importBatchConfig(link, "", false)
        val guid = MmkvManager.decodeAllServerList().firstOrNull()
        if (imported.first > 0 && guid != null) {
            MmkvManager.setSelectServer(guid)
            kv.encode("seeded_v2", true)
        } else {
            throw IllegalStateException("No se pudo importar la configuracion VMess")
        }
    }
}
EOK

if ! grep -q 'InterfreeBootstrap.run(this)' "$MAIN"; then
  grep -q '^import com.v2ray.ang.InterfreeBootstrap$' "$MAIN" || sed -i '/^package /a\\nimport com.v2ray.ang.InterfreeBootstrap' "$MAIN"
  grep -q 'super.onCreate(savedInstanceState)' "$MAIN" || { echo "No encontre onCreate compatible en MainActivity"; exit 1; }
  sed -i '0,/super.onCreate(savedInstanceState)/s//super.onCreate(savedInstanceState)\n        InterfreeBootstrap.run(this)/' "$MAIN"
fi
grep -q 'InterfreeBootstrap.run(this)' "$MAIN" || { echo "No pude enganchar onCreate"; exit 1; }
echo "OK: branding aplicado. Modo: $([ -n "$BAKED" ] && echo 'UUID incluido' || echo 'pide codigo al abrir')"
