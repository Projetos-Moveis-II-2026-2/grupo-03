# Como Abrir e Demonstrar o FocoDeck no Android Studio

Este guia descreve o passo a passo para inspecionar o pacote de publicação (`.aab`) e executar o aplicativo **FocoDeck** no Android Studio.

---

## 1. Pré-requisitos

- **Flutter SDK** configurado no sistema.
- **Android Studio** instalado com **Android SDK** e pelo menos um emulador configurado (ou dispositivo físico Android com Depuração USB ativada).
- Arquivo **`.env`** na raiz do projeto contendo as variáveis de conexão:
  ```env
  SUPABASE_URL=https://seu-projeto.supabase.co
  SUPABASE_PUBLISHABLE_KEY=sua-chave-publica
  ```

---

## 2. Como Abrir o Projeto no Android Studio

1. Abra o **Android Studio**.
2. No menu superior, clique em **File → Open...** (ou **Open** na tela inicial).
3. Selecione a **pasta raiz do repositório** (onde está o arquivo `pubspec.yaml` e as pastas `lib/`, `android/`, `documentacao/`).
4. Clique em **OK** e aguarde a indexação inicial.

> **Importante:** sempre abra a **pasta raiz** do projeto Flutter, e não a subpasta `android/` isoladamente, para que os comandos Flutter e o `.env` funcionem corretamente.

---

## 3. Como Inspecionar o Arquivo `.aab` Gerado

O pacote oficial de publicação (**Android App Bundle**) encontra-se em:
- `release/app-release.aab` *(cópia versionada para entrega)*
- `build/app/outputs/bundle/release/app-release.aab` *(saída padrão do build)*

Para inspecionar o conteúdo sem precisar de emulador:

1. No menu superior do Android Studio, clique em **Build → Analyze APK...**.
2. Selecione o arquivo `release/app-release.aab`.
3. Na tela de análise, é possível verificar:
   - `AndroidManifest.xml` final (nome `FocoDeck`, `applicationId` `br.edu.focodeck.app` e permissão `INTERNET`);
   - Recursos, ícones e bibliotecas nativas compiladas;
   - Tamanho total do pacote (~50,4 MB).

Para conferir a assinatura digital pelo terminal (na raiz do projeto):
```powershell
keytool -printcert -jarfile release/app-release.aab
```

---

## 4. Como Executar no Emulador Android

### Passo 1 — Ligar o Emulador
1. No painel lateral direito do Android Studio, abra **Device Manager**.
2. Caso ainda não tenha um dispositivo virtual, clique em **+** (**Add Device**), selecione um perfil de celular (ex.: *Medium Phone*) e conclua com **Finish**.
3. Clique no ícone **▶** ao lado do dispositivo virtual e aguarde o sistema Android inicializar.

### Passo 2 — Configurar o `--dart-define-from-file=.env` e Rodar

**Opção A — Pelo botão Run (▶) do Android Studio:**
1. Na barra superior, clique no seletor de configuração ao lado do botão **▶** e escolha **Edit Configurations...**.
2. Selecione a configuração **`main.dart`**.
3. No campo **Additional run args**, informe:
   ```text
   --dart-define-from-file=.env
   ```
4. Clique em **OK**, selecione o emulador ativo na barra superior e clique em **▶ (Run)**.

**Opção B — Pelo Terminal integrado do Android Studio (`>_`):**
```powershell
flutter pub get
flutter run --dart-define-from-file=.env
```
Se houver mais de um dispositivo listado, selecione o número correspondente ao emulador Android (ou execute `flutter run -d chrome --dart-define-from-file=.env` para testar no navegador).
