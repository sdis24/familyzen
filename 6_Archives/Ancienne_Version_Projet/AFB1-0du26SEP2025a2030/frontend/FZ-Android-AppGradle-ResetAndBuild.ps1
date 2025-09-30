param(
  [Parameter(Mandatory=$true)][string]$ProjectRoot,     # racine du FRONTEND
  [string]$AppId       = "com.sdis24.familyzen",
  [int]   $VersionCode = 10100,
  [string]$VersionName = "1.0.10",
  [string]$KeyAlias    = "upload",
  [switch]$Build
)

$ErrorActionPreference = "Stop"
function W($p,$t){ $enc = New-Object System.Text.UTF8Encoding($false); [IO.File]::WriteAllText($p,$t,$enc) }
function B($p){ if(Test-Path $p){ Copy-Item $p "$p.bak_$(Get-Date -Format yyyyMMddHHmmss)" -Force } }

$AND = Join-Path $ProjectRoot "android"
$APP = Join-Path $AND "app\build.gradle"
if(!(Test-Path $APP)){ throw "Introuvable: $APP (fais d'abord: npm i && npx cap sync android)" }

# ===== BUILD.GRADLE (app) — contenu minimal propre & compatible AGP 8 =====
$appClean = @"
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

B $APP
W $APP $appClean
Write-Host "✔ app/build.gradle réécrit au propre" -ForegroundColor Green

# ===== Build optionnel =====
if($Build){
  if(-not $env:FZ_STORE_PWD -or -not $env:FZ_KEY_PWD){
    Write-Host "ℹ Définis FZ_STORE_PWD et FZ_KEY_PWD dans cette session avant le build." -ForegroundColor Yellow
  }
  Push-Location $AND
  try{
    .\gradlew --no-daemon clean :app:bundleRelease
    $AAB = Join-Path $AND "app\build\outputs\bundle\release\app-release.aab"
    if(Test-Path $AAB){
      Get-Item $AAB | Select FullName,@{n='SizeMB';e={[math]::Round($_.Length/1MB,2)}},LastWriteTime | Format-List
      .\gradlew :app:signingReport
    } else {
      Write-Host "✖ AAB non généré" -ForegroundColor Red
    }
  } finally { Pop-Location }
}
