param(
  [Parameter(Mandatory=$true)][string]$ProjectRoot,
  [string]$AppId       = "com.sdis24.familyzen",
  [int]   $VersionCode = 10100,
  [string]$VersionName = "1.0.10",
  [string]$KeyAlias    = "upload",
  [switch]$RecreateKeystore
)

$ErrorActionPreference = "Stop"
function Write-NoBom([string]$Path,[string]$Text){
  $enc = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllText($Path,$Text,$enc)
}

# Paths
$AND = Join-Path $ProjectRoot "android"
$APP = Join-Path $AND "app\build.gradle"
$KS  = Join-Path $AND "keystore\upload_keystore.jks"

if(-not (Test-Path $APP)){ throw "Introuvable: $APP (exécute d'abord npm i && npx cap sync android)" }

# ---- build.gradle propre (un seul bloc android + deps)
$gradle = @"
android {
    namespace "$AppId"

    compileSdkVersion 35

    defaultConfig {
        applicationId "$AppId"
        minSdkVersion 24
        targetSdkVersion 35
        versionCode $VersionCode
        versionName "$VersionName"
    }

    signingConfigs {
        release {
            storeFile file("./keystore/upload_keystore.jks")
            storePassword System.getenv("FZ_STORE_PWD") ?: project.findProperty("FZ_STORE_PWD")
            keyAlias "$KeyAlias"
            keyPassword System.getenv("FZ_KEY_PWD") ?: project.findProperty("FZ_KEY_PWD")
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

# Sauvegarde puis écriture NoBOM
Copy-Item $APP "$APP.bak_$(Get-Date -Format yyyyMMddHHmmss)" -Force
Write-NoBom $APP $gradle
Write-Host "✓ app/build.gradle réécrit proprement (UTF-8 sans BOM, bloc unique)" -ForegroundColor Green

# ---- Keystore
$ksDir = Split-Path $KS -Parent
if(!(Test-Path $ksDir)){ New-Item -ItemType Directory -Force -Path $ksDir | Out-Null }

$keytool = (Get-Command keytool -ErrorAction SilentlyContinue).Source
if(-not $keytool){ throw "keytool introuvable. Installe JDK 17 et vérifie JAVA_HOME/PATH." }

if($RecreateKeystore -or !(Test-Path $KS)){
  if(-not $env:FZ_STORE_PWD -or -not $env:FZ_KEY_PWD){ throw "Définis FZ_STORE_PWD et FZ_KEY_PWD avant -RecreateKeystore" }
  & $keytool -genkeypair -v -keystore $KS -storetype JKS `
    -alias $KeyAlias -keyalg RSA -keysize 4096 -validity 10950 `
    -dname "CN=FamilyZen, OU=Dev, O=SDIS24, L=Perigueux, ST=NA, C=FR" `
    -storepass $env:FZ_STORE_PWD -keypass $env:FZ_KEY_PWD
  Write-Host "✓ Keystore créé → $KS" -ForegroundColor Green
}

# Vérifie les secrets
if($env:FZ_STORE_PWD -and $env:FZ_KEY_PWD){
  try{
    & $keytool -list -v -keystore $KS -storepass $env:FZ_STORE_PWD | Select-String "Alias name|SHA1:|SHA-256" | ForEach-Object { $_.Line } | Write-Host
    & $keytool -list -alias $KeyAlias -keystore $KS -storepass $env:FZ_STORE_PWD -keypass $env:FZ_KEY_PWD | Out-Null
    Write-Host "✓ MDP keystore/alias valides" -ForegroundColor Green
  }catch{
    throw "❌ Keystore/alias invalide(s). Vérifie FZ_STORE_PWD / FZ_KEY_PWD ou relance avec -RecreateKeystore"
  }
}else{
  Write-Host "ℹ Aucun mot de passe dans l'environnement, Gradle tentera via gradle.properties si présent." -ForegroundColor Yellow
}

# ---- Build
Push-Location $AND
try{
  .\gradlew --no-daemon clean :app:signingReport
  .\gradlew --no-daemon :app:bundleRelease
  $AAB = Join-Path $AND "app\build\outputs\bundle\release\app-release.aab"
  if(Test-Path $AAB){
    Get-Item $AAB | Select FullName,@{n='SizeMB';e={[math]::Round($_.Length/1MB,2)}},LastWriteTime | Format-List
  }else{
    Write-Host "❌ AAB non généré" -ForegroundColor Red
  }
} finally {
  Pop-Location
}
