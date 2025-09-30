param(
  [Parameter(Mandatory=$true)][string]$ProjectRoot,   # racine du FRONTEND
  [string]$AppId       = "com.sdis24.familyzen",
  [int]   $VersionCode = 10100,
  [string]$VersionName = "1.0.10",
  [string]$KeyAlias    = "upload",
  [switch]$Build
)

$ErrorActionPreference = "Stop"
function Write-Utf8NoBom([string]$Path,[string]$Text){
  $enc = New-Object System.Text.UTF8Encoding($false)  # UTF-8 SANS BOM
  [System.IO.File]::WriteAllText($Path,$Text,$enc)
}

# chemins
$AND = Join-Path $ProjectRoot "android"
$APP = Join-Path $AND "app\build.gradle"
$KS  = Join-Path $AND "keystore\upload_keystore.jks"

if(!(Test-Path $APP)){ throw "Introuvable: $APP (fais d'abord npm i && npx cap sync android)" }
if(!(Test-Path $KS)){  Write-Host "• Keystore manquant: $KS" -ForegroundColor Yellow }

# ------- build.gradle propre, complet et minimal -------
$gradle = @"
plugins {
    id 'com.android.application'
}

android {
    namespace '$AppId'
    compileSdkVersion 35

    defaultConfig {
        applicationId '$AppId'
        minSdkVersion 24
        targetSdkVersion 35
        versionCode $VersionCode
        versionName '$VersionName'
    }

    signingConfigs {
        release {
            // chemin correct depuis android/app -> android/keystore
            storeFile file('../keystore/upload_keystore.jks')
            storePassword (project.findProperty('FZ_STORE_PWD') ?: System.getenv('FZ_STORE_PWD'))
            keyAlias '$KeyAlias'
            keyPassword (project.findProperty('FZ_KEY_PWD') ?: System.getenv('FZ_KEY_PWD'))
        }
    }

    buildTypes {
        release {
            minifyEnabled false
            shrinkResources false
            signingConfig signingConfigs.release
        }
    }

    compileOptions {
        sourceCompatibility JavaVersion.VERSION_17
        targetCompatibility JavaVersion.VERSION_17
    }

    packagingOptions {
        resources {
            excludes += ['META-INF/DEPENDENCIES','META-INF/LICENSE*','META-INF/NOTICE*']
        }
    }
}

dependencies {
    implementation 'com.google.android.material:material:1.12.0'
    implementation project(':capacitor-android')
}
"@

# 1) Écrit SANS BOM et écrase tout doublon/garbage antérieur
Write-Utf8NoBom $APP $gradle
Write-Host "✓ app/build.gradle réécrit proprement (UTF-8 sans BOM, chemin keystore corrigé)" -ForegroundColor Green

# 2) Contrôle anti-BOM / bloc plugins (regex correcte)
$bytes = [System.IO.File]::ReadAllBytes($APP)
if($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191){
  throw "BOM detected at file start"
}
$appRaw = Get-Content $APP -Raw
if(-not ($appRaw -match '^\s*plugins\s*\{' )){
  throw "plugins block missing (first non-empty line must be 'plugins {')"
}

# 3) Option : build signé
if($Build){
  if(-not $env:FZ_STORE_PWD -or -not $env:FZ_KEY_PWD){
    throw "Définis FZ_STORE_PWD et FZ_KEY_PWD dans cette session avant -Build."
  }

  # vérifie alias/mdp si possible
  $keytool = (Get-Command keytool -ErrorAction SilentlyContinue).Source
  if($keytool -and (Test-Path $KS)){
    try{
      & $keytool -list -v -keystore $KS -alias $KeyAlias -storepass $env:FZ_STORE_PWD -keypass $env:FZ_KEY_PWD |
        Select-String -Pattern 'Alias name|SHA1:|SHA-256:' | ForEach-Object { $_.Line } |
        ForEach-Object { Write-Host $_ -ForegroundColor Yellow }
    }catch{
      Write-Host "✗ keytool a échoué (alias ou MDP ?)" -ForegroundColor Red
    }
  }

  Push-Location $AND
  try{
    .\gradlew --no-daemon clean :app:signingReport :app:bundleRelease
    $AAB = Join-Path $AND "app\build\outputs\bundle\release\app-release.aab"
    if(Test-Path $AAB){
      Get-Item $AAB | Select FullName,@{n='SizeMB';e={[math]::Round($_.Length/1MB,2)}},LastWriteTime | Format-List
      Write-Host "✓ AAB généré" -ForegroundColor Green
    }else{
      Write-Host "✗ AAB non généré" -ForegroundColor Red
    }
  } finally { Pop-Location }
}
