param(
  [Parameter(Mandatory=$true)][string]$ProjectRoot,
  [switch]$Build
)

$ErrorActionPreference = 'Stop'
function Backup($p){ if(Test-Path $p){ Copy-Item $p "$p.bak_$(Get-Date -Format yyyyMMddHHmmss)" -Force } }
function WriteUtf8($p,$t){ $enc = New-Object System.Text.UTF8Encoding($false); [IO.File]::WriteAllText($p,$t,$enc) }

# --- Normalise et sécurise le chemin reçu
$ProjectRoot = $ProjectRoot.Trim().Trim('"')
try { $ProjectRoot = [IO.Path]::GetFullPath($ProjectRoot) } catch { throw "ProjectRoot invalide: [$ProjectRoot]" }

$AND = Join-Path $ProjectRoot 'android'
$APP = Join-Path $AND 'app\build.gradle'

Write-Host "ProjectRoot = [$ProjectRoot]" -ForegroundColor Cyan
Write-Host "build.gradle = [$APP]" -ForegroundColor Cyan

if(!(Test-Path $APP)){ throw "Introuvable : $APP (fais d'abord: npm i && npx cap sync android)" }

$app = Get-Content $APP -Raw

# 1) Supprime tout packagingOptions au niveau racine
$app = [regex]::Replace($app,'(?ms)^\s*packagingOptions\s*\{.*?\}\s*','')

# 2) Ajoute packagingOptions à l’intérieur de android { ... } s’il manque
if(-not ([regex]::IsMatch($app,'android\s*\{(?s).*?packagingOptions\s*\{'))){
  $injection = @"
    packagingOptions {
        resources {
            excludes += ['META-INF/DEPENDENCIES','META-INF/LICENSE*','META-INF/NOTICE*']
        }
    }
"@
  $app = $app -replace '(android\s*\{)', "`$1`r`n$injection"
}

# 3) Ajoute signingConfigs.release si absent
if(-not ([regex]::IsMatch($app,'signingConfigs\s*\{\s*release'))){
  $signing = @"
    signingConfigs {
        release {
            storeFile file('./keystore/upload_keystore.jks')
            storePassword System.getenv('FZ_STORE_PWD') ?: project.findProperty('FZ_STORE_PWD')
            keyAlias 'upload'
            keyPassword System.getenv('FZ_KEY_PWD') ?: project.findProperty('FZ_KEY_PWD')
        }
    }
"@
  $app = $app -replace '(android\s*\{)', "`$1`r`n$signing"
}

# 4) S’assure que buildTypes.release utilise la signature
if($app -match 'buildTypes\s*\{(?s).*?release\s*\{(?s).*?\}'){
  if($app -notmatch 'release(?s).*?signingConfig\s+signingConfigs\.release'){
    $app = $app -replace '(buildTypes\s*\{(?s).*?release\s*\{)', "`$1`r`n            signingConfig signingConfigs.release"
  }
}else{
  $bt = @"
    buildTypes {
        release {
            minifyEnabled false
            shrinkResources false
            signingConfig signingConfigs.release
        }
    }
"@
  $app = $app -replace '(android\s*\{)', "`$1`r`n$bt"
}

Backup $APP
WriteUtf8 $APP $app
Write-Host "✔ build.gradle corrigé (packagingOptions déplacé + signature vérifiée)" -ForegroundColor Green

# 5) Build optionnel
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
