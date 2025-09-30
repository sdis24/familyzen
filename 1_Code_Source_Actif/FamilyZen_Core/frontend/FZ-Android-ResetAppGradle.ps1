param(
  [Parameter(Mandatory=$true)][string]$ProjectRoot,
  [string]$AppId       = "com.sdis24.familyzen",
  [int]   $VersionCode = 10100,
  [string]$VersionName = "1.0.10",
  [string]$KeyAlias    = "upload",
  [switch]$Build
)

$ErrorActionPreference = 'Stop'
function Backup($p){ if(Test-Path $p){ Copy-Item $p "$p.bak_$(Get-Date -Format yyyyMMddHHmmss)" -Force } }
function WriteUtf8NoBom($p,$t){ $enc = New-Object System.Text.UTF8Encoding($false); [IO.File]::WriteAllText($p,$t,$enc) }

# Normalise le chemin
$ProjectRoot = $ProjectRoot.Trim().Trim('"')
$ProjectRoot = [IO.Path]::GetFullPath($ProjectRoot)

$AND = Join-Path $ProjectRoot 'android'
$APP = Join-Path $AND 'app\build.gradle'

if(!(Test-Path $APP)){ throw "Introuvable : $APP (fais d'abord: npm i && npx cap sync android)" }

# ---- Contenu propre (UN SEUL bloc android { ... })
$clean = @"
plugins {
    id 'com.android.application'
}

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
            // keystore créé dans android/keystore → depuis android/app = ../keystore/...
            storeFile file("../keystore/upload_keystore.jks")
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

Backup $APP
WriteUtf8NoBom $APP $clean
Write-Host "✔ Réécrit: $APP (gradle propre, chemin keystore correct)" -ForegroundColor Green

if($Build){
  if(-not (Test-Path (Join-Path $AND 'keystore\upload_keystore.jks'))){
    Write-Host "⚠ Keystore manquant: android\keystore\upload_keystore.jks" -ForegroundColor Yellow
  }
  Push-Location $AND
  try{
    .\gradlew --no-daemon clean :app:bundleRelease
    $AAB = Join-Path $AND 'app\build\outputs\bundle\release\app-release.aab'
    if(Test-Path $AAB){
      Get-Item $AAB | Select FullName,@{n='SizeMB';e={[math]::Round($_.Length/1MB,2)}},LastWriteTime | Format-List
      .\gradlew :app:signingReport
    } else {
      Write-Host "✗ AAB non généré" -ForegroundColor Red
    }
  } finally { Pop-Location }
}
