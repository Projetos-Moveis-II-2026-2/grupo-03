# IMPROVE 04 — Configuração de Release Android (`.aab`)

## Objetivo
Preparar a identidade e assinatura do pacote Android para geração do Android App Bundle (`.aab`) exigido na entrega final.

## Arquivos
- `android/app/build.gradle.kts`
- `android/app/src/main/AndroidManifest.xml`
- `android/app/src/main/kotlin/br/edu/focodeck/app/MainActivity.kt`

## Já configurado no repositório
- `android:label="FocoDeck"` e permissão `INTERNET` no `AndroidManifest.xml`.
- `namespace` e `applicationId` = `br.edu.focodeck.app` (pacote da `MainActivity` acompanha).
- `version: 1.0.0+1` no `pubspec.yaml` (aumentar o `+N` a cada `.aab` enviado à Play Store).
- Assinatura `release` lida de `android/key.properties` (ignorado pelo Git, assim como `*.jks`).
- Sem `key.properties`, `flutter run --release` e APKs de teste usam a chave de debug, mas o `bundleRelease` **falha de propósito**: um `.aab` assinado com a chave de debug é recusado pela Play Store.

## Passo a passo para gerar o `.aab`
Requer o Android SDK instalado (Android Studio) na máquina que gera o build.

1. **Criar a chave de upload** (uma única vez; guarde o arquivo e as senhas fora do repositório — sem eles não é possível publicar atualizações):
   ```powershell
   keytool -genkey -v -keystore "$env:USERPROFILE\focodeck-upload.jks" -keyalg RSA -keysize 2048 -validity 10000 -alias focodeck
   ```
2. **Criar `android/key.properties`** (não versionar):
   ```properties
   storePassword=<senha da keystore>
   keyPassword=<senha da chave>
   keyAlias=focodeck
   storeFile=C:/Users/<usuario>/focodeck-upload.jks
   ```
3. **Gerar o bundle** — o `--dart-define-from-file=.env` é obrigatório: sem `SUPABASE_URL`/`SUPABASE_PUBLISHABLE_KEY` o app fecha ao abrir.
   ```powershell
   flutter clean
   flutter build appbundle --release --dart-define-from-file=.env
   ```
   Saída: `build/app/outputs/bundle/release/app-release.aab`
4. **Conferir a assinatura** (deve mostrar o alias `focodeck`, não `androiddebugkey`):
   ```powershell
   keytool -printcert -jarfile build/app/outputs/bundle/release/app-release.aab
   ```
