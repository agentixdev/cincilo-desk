"""Generates .github/workflows/cincilo-android.yml in the fork from upstream's
flutter-build.yml (Android jobs only), so upstream changes can be re-applied."""
import io, re, sys

src = io.open('.github/workflows/flutter-build.yml', encoding='utf-8').read().replace('\r\n', '\n')
win = io.open('.github/workflows/cincilo-windows.yml', encoding='utf-8').read().replace('\r\n', '\n')

env_block = win[win.index('\nenv:\n') + 1: win.index('\njobs:\n') + 1]

def job(name, nxt):
    a = src.index('\n  %s:\n' % name) + 1
    b = src.index('\n  %s:\n' % nxt) + 1
    return src[a:b]

libs = job('build-rustdesk-android', 'build-rustdesk-android-universal')
# keep everything up to and including the library upload; drop the per-ABI apk build
cut = libs.index('      - name: Build rustdesk\n')
libs = libs[:cut].rstrip('\n') + '\n\n'
libs = libs.replace('name: build rustdesk android apk ${{ matrix.job.target }}', 'name: helper library ${{ matrix.job.target }}')

uni = job('build-rustdesk-android-universal', 'build-rustdesk-linux')
uni = uni.replace('name: build rustdesk android universal apk', 'name: Cincilo Help apk (all phones)')
uni = uni.replace('    if: ${{ inputs.upload-artifact }}\n', '')
uni = uni.replace('signed-apk/rustdesk-${{ env.VERSION }}-universal${{ env.suffix }}.apk', 'signed-apk/unsigned.apk')
cut = uni.index('      # https://github.com/r0adkll/sign-android-release')
uni = uni[:cut]
uni += '''      - name: Sign the apk with the Cincilo release key
        shell: bash
        env:
          KS_B64: ${{ secrets.ANDROID_KEYSTORE_BASE64 }}
          KS_PASS: ${{ secrets.ANDROID_KEYSTORE_PASSWORD }}
          KS_ALIAS: ${{ secrets.ANDROID_KEY_ALIAS }}
        run: |
          [ -n "$KS_B64" ] || { echo "::error::signing secrets are missing"; exit 1; }
          echo "$KS_B64" | base64 -d > "$RUNNER_TEMP/ks.p12"
          APKSIGNER=$(ls /usr/local/lib/android/sdk/build-tools/*/apksigner | sort -V | tail -1)
          "$APKSIGNER" sign --ks "$RUNNER_TEMP/ks.p12" --ks-pass env:KS_PASS \\
            --ks-key-alias "$KS_ALIAS" --out signed-apk/cincilo-help.apk signed-apk/unsigned.apk
          rm -f "$RUNNER_TEMP/ks.p12" signed-apk/unsigned.apk
          "$APKSIGNER" verify --verbose signed-apk/cincilo-help.apk | head -5
          AAPT=$(ls /usr/local/lib/android/sdk/build-tools/*/aapt2 | sort -V | tail -1)
          "$AAPT" dump badging signed-apk/cincilo-help.apk | grep -E "^package|application-label:|native-code"

      - name: Upload apk
        uses: actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a # v7.0.1
        with:
          name: cincilo-help-apk
          path: signed-apk/cincilo-help.apk
          if-no-files-found: error

      - name: Publish Release
        if: ${{ inputs.publish }}
        uses: softprops/action-gh-release@de2c0eb89ae2a093876385947365aca7b0e5f844 # v1
        with:
          prerelease: true
          tag_name: ${{ env.TAG_NAME }}
          files: |
            signed-apk/cincilo-help.apk
'''

dart_check = '''  dart-check:
    name: Dart check + unit tests
    needs: [generate-bridge]
    runs-on: ubuntu-24.04
    steps:
      - name: Checkout source code
        uses: actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4
      - name: Install flutter
        uses: subosito/flutter-action@1a449444c387b1966244ae4d4f8c696479add0b2 # v2
        with:
          channel: "stable"
          flutter-version: ${{ env.ANDROID_FLUTTER_VERSION }}
      - name: Restore bridge files
        uses: actions/download-artifact@3e5f45b2cfb9172054b4087a40e8e0b5a5461e7c # v8.0.1
        with:
          name: bridge-artifact
          path: ./
      - name: Analyze the files this fork changes, run the helper tests
        working-directory: flutter
        run: |
          flutter pub get
          flutter analyze --no-fatal-infos --no-fatal-warnings \\
            lib/cincilo.dart lib/common.dart lib/mobile/pages/server_page.dart \\
            lib/mobile/pages/home_page.dart lib/desktop/pages/server_page.dart
          flutter test test/cincilo_test.dart

'''

head = '''name: Cincilo helper (Android)

# Builds "Cincilo Help" for Android from this fork: one apk for arm64, 32-bit arm
# and x86_64 (the last one lets the control test run in an emulator), signed with
# the Cincilo release key and published to the release named by `upload-tag`.
# GENERATED from flutter-build.yml (Android jobs) by a script; see the commit
# message. Re-generate rather than hand-editing when upstream changes.
on:
  workflow_dispatch:
    inputs:
      upload-tag:
        type: string
        default: "cincilo-helper"
      publish:
        type: boolean
        default: true

permissions:
  contents: write

'''
env_block = env_block.replace('  UPLOAD_ARTIFACT: "${{ inputs.upload-artifact }}"\n', '  UPLOAD_ARTIFACT: "true"\n')
env_block = env_block.replace('  PUBLISH_UPDATE_METADATA: "${{ inputs.publish-update-metadata }}"\n', '')
libs = libs.replace("sudo apt-get install -y \
", "sudo apt-get install -y -o Acquire::Retries=5 \
")
uni = uni.replace("sudo apt-get install -y \
", "sudo apt-get install -y -o Acquire::Retries=5 \
")
out = head + env_block + 'jobs:\n  generate-bridge:\n    uses: ./.github/workflows/bridge.yml\n\n' + dart_check + libs + uni
assert 'inputs.upload-artifact' not in out, 'stale input reference'
io.open('.github/workflows/cincilo-android.yml', 'w', encoding='utf-8', newline='\n').write(out)
print(len(out.splitlines()), 'lines')
