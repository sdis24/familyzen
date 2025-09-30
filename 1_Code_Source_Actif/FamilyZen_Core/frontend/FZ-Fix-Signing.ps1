param([Parameter(Mandatory=$true)][string]$ProjectRoot)

$ErrorActionPreference = "Stop"
function W($p,$t){$enc=New-Object System.Text.UTF8Encoding($false);[IO.File]::WriteAllText($p,$t,$enc)}
function B($p){if(Test-Path $p){Copy-Item $p "$p.bak_$(Get-Date -Format yyyyMMddHHmmss)" -Force}}

# chemins
$AND = Join-Path $ProjectRoot "android"
$APP = Join-Path $AND "app\build.gradle"
$KS  = Join-Path $AND "keystore\upload_keystore.jks"
$GP1 = Join-Path $AND "gradle.properties"
$GP0 = Join-Path $ProjectRoot "gradle.properties"

if(!(Test-Path $APP)){throw "Introuvable: $APP"}
if(!(Test-Path $KS)){ throw "Introuvable: $KS" }
if([string]::IsNullOrWhiteSpace($env:FZ_STORE_PWD) -or [string]::IsNullOrWhiteSpace($env:FZ_KEY_PWD)){
  throw "Définis FZ_STORE_PWD et FZ_KEY_PWD avant d'exécuter le script."
}

# 1) Réécrit app/build.gradle propre & complet (inclut plugins)
#    (AppId/Version relis depuis capacitor.config.json si dispo)
$cfg = Join-Path $ProjectRoot "capacitor.config.json"
$AppId = "com.sdis24.familyzen"; $VersionCode = 10100; $VersionName = "1.0.10"; $KeyAlias = "upload"
if(Test-Path $cfg){ try{ $j = Get-Content $cfg -Raw | ConvertFrom-Json; if($j.appId){$AppId=$j.appId} }catch{} }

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
            // keystore au bon endroit (android/keystore)
            storeFile file('../keystore/upload_keystore.jks')
            // IMPORTANT : ENV prioritaire, sinon gradle.properties peut "masquer"
            storePassword (System.getenv('FZ_STORE_PWD') ?: project.findProperty('FZ_STORE_PWD'))
            keyAlias '$KeyAlias'
            keyPassword (System.getenv('FZ_KEY_PWD') ?: project.findProperty('FZ_KEY_PWD'))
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

B $APP; W $APP $gradle
Write-Host "✔ app/build.gradle réécrit (UTF-8 sans BOM, plugins + chemin keystore OK)" -ForegroundColor Green

# 2) Purge des mots de passe éventuels dans gradle.properties
foreach($gp in @($GP1,$GP0)){
  if(Test-Path $gp){
    $orig = Get-Content $gp -Raw
    $purged = ($orig -split "`r?`n") | ? {$_ -notmatch '^\s*FZ_(STORE|KEY)_PWD\s*='} | Out-String
    if($purged -ne $orig){ B $gp; W $gp $purged; Write-Host "✔ $(Split-Path $gp -Leaf) : lignes FZ_* purgées" -ForegroundColor Green }
  }
}

# 3) keytool : vérifie mdp + convertit JKS -> PKCS12 si besoin
$keytool = (Get-Command keytool -ErrorAction SilentlyContinue).Source
if(-not $keytool){ throw "keytool introuvable (JDK 17 requis)" }
$alias="upload"

try{
  & $keytool -list -v -keystore $KS -alias $alias -storepass $env:FZ_STORE_PWD -keypass $env:FZ_KEY_PWD |
    Select-String -Pattern 'Alias name|SHA1:|SHA-256:' | % { $_.Line } | % { Write-Host $_ -ForegroundColor Yellow }
  Write-Host "✔ Alias/MDP valides" -ForegroundColor Green
}catch{
  Write-Host "✘ Echec d'ouverture du keystore/alias (mdp/alias ?)" -ForegroundColor Red; throw
}

$kt = (& $keytool -list -keystore $KS -storepass $env:FZ_STORE_PWD 2>$null | Select-String 'Keystore type:').Line
if($kt -match 'JKS'){
  Write-Host "→ Conversion JKS → PKCS12 ..." -ForegroundColor Cyan
  & $keytool -importkeystore `
    -srckeystore $KS -destkeystore $KS -deststoretype pkcs12 `
    -srcstorepass $env:FZ_STORE_PWD -deststorepass $env:FZ_STORE_PWD `
    -srcalias $alias -destalias $alias `
    -srckeypass $env:FZ_KEY_PWD -destkeypass $env:FZ_KEY_PWD `
    -noprompt
  Write-Host "✔ Conversion effectuée" -ForegroundColor Green
}

# 4) Build
Push-Location $AND
try{
  .\gradlew --no-daemon clean :app:signingReport :app:bundleRelease
  $aab = Join-Path $AND "app\build\outputs\bundle\release\app-release.aab"
  if(Test-Path $aab){
    Get-Item $aab | Select FullName,@{n='SizeMB';e={[math]::Round($_.Length/1MB,2)}},LastWriteTime | Format-List
    Write-Host "✅ AAB généré" -ForegroundColor Green
  } else { Write-Host "❌ AAB non généré" -ForegroundColor Red }
} finally { Pop-Location }
