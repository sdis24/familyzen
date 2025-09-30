param(
  [Parameter(Mandatory=$true)][string]$ProjectRoot,   # racine FRONTEND
  [Parameter(Mandatory=$true)][string]$KeystorePath,  # chemin absolu vers le keystore HISTORIQUE
  [Parameter(Mandatory=$true)][string]$StorePass,     # mot de passe du keystore
  [Parameter(Mandatory=$true)][string]$KeyAlias,      # alias (souvent "upload")
  [Parameter(Mandatory=$true)][string]$KeyPass,       # mot de passe de l’alias
  [switch]$Build                                      # ajoute -Build pour construire l’AAB
)

$ErrorActionPreference = "Stop"

function Write-Utf8NoBom([string]$Path,[string]$Text){
  $enc = New-Object System.Text.UTF8Encoding($false)
  [IO.File]::WriteAllText($Path,$Text,$enc)
}
function Backup([string]$p){ if(Test-Path $p){ Copy-Item $p "$p.bak_$(Get-Date -Format yyyyMMddHHmmss)" -Force } }

$AND = Join-Path $ProjectRoot 'android'
$APP = Join-Path $AND 'app\build.gradle'
if(!(Test-Path $APP)){ throw "Introuvable: $APP (fais d’abord: npm i && npx cap sync android)" }
if(!(Test-Path $KeystorePath)){ throw "Keystore introuvable: $KeystorePath" }

$keytool = (Get-Command keytool -ErrorAction SilentlyContinue).Source
if(-not $keytool){ throw "keytool introuvable. Installe JDK 17 et vérifie JAVA_HOME/PATH." }

# -- Lire l’empreinte SHA1 de l’alias choisi
try{
  $info = & $keytool -list -v -keystore $KeystorePath -alias $KeyAlias -storepass $StorePass -keypass $KeyPass 2>$null
}catch{
  throw "Lecture alias '$KeyAlias' impossible. Vérifie keystore/mots de passe."
}
$aliasSha1Line = $info | Select-String -Pattern 'SHA1:' | Select-Object -First 1
if(-not $aliasSha1Line){ throw "Impossible de récupérer le SHA1 de l’alias '$KeyAlias'." }
$aliasSHA1 = ($aliasSha1Line.Line -replace '.*SHA1:\s*','').Trim()
Write-Host ("✓ Keystore OK → Alias: {0} | SHA1: {1}" -f $KeyAlias,$aliasSHA1) -ForegroundColor Green

# -- Patch build.gradle : storeFile vers chemin ABSOLU + alias
$ksGradle = ($KeystorePath -replace '\\','/')
$appTxt = Get-Content $APP -Raw

if($appTxt -notmatch 'signingConfigs\s*\{'){
  Write-Host "⚠ Aucun bloc signingConfigs repéré, ajout du bloc release…" -ForegroundColor Yellow
  $androidBlock = @"
android {
    signingConfigs {
        release {
            storeFile file('$ksGradle')
            storePassword System.getenv('FZ_STORE_PWD') ?: project.findProperty('FZ_STORE_PWD')
            keyAlias '$KeyAlias'
            keyPassword System.getenv('FZ_KEY_PWD') ?: project.findProperty('FZ_KEY_PWD')
        }
    }
    buildTypes { release { signingConfig signingConfigs.release } }
}
"@
  if($appTxt -match 'dependencies\s*\{'){
    $appTxt = $appTxt -replace 'dependencies\s*\{',"${androidBlock}`r`n`r`ndependencies {"
  } else {
    $appTxt += "`r`n$androidBlock"
  }
}else{
  $appTxt = $appTxt -replace "storeFile\s+file\([^)]+\)","storeFile file('$ksGradle')"
  $appTxt = $appTxt -replace "keyAlias\s+['""][^'""]+['""]","keyAlias '$KeyAlias'"
}

Backup $APP
Write-Utf8NoBom $APP $appTxt
Write-Host "✓ app/build.gradle mis à jour (storeFile + alias)" -ForegroundColor Green

# -- MDP pour Gradle
$env:FZ_STORE_PWD = $StorePass
$env:FZ_KEY_PWD   = $KeyPass

# -- Build + vérification de la signature finale
if($Build){
  Push-Location $AND
  try{
    .\gradlew --no-daemon clean :app:signingReport :app:bundleRelease
  } finally { Pop-Location }

  $AAB = Join-Path $AND "app\build\outputs\bundle\release\app-release.aab"
  if(Test-Path $AAB){
    Write-Host "✓ AAB généré: $AAB" -ForegroundColor Green
    $aabSha1 = (& $keytool -printcert -jarfile $AAB | Select-String -Pattern 'SHA1:' | Select-Object -First 1).Line -replace '.*SHA1:\s*',''
    $aabSha1 = $aabSha1.Trim()
    Write-Host ("→ SHA1 app-release.aab: {0}" -f $aabSha1) -ForegroundColor Cyan
    if($aabSha1.ToUpper() -ne $aliasSHA1.ToUpper()){
      Write-Host "✗ ATTENTION: le SHA1 du .aab ≠ SHA1 de l’alias ($aliasSHA1)" -ForegroundColor Red
    } else {
      Write-Host "✅ OK: le .aab est signé avec la bonne clé ($aliasSHA1)" -ForegroundColor Green
    }
    # Export PEM (utile si Google demande le cert)
    $pem = Join-Path $ProjectRoot "upload_cert_$((Get-Date).ToString('yyyyMMdd_HHmm')).pem"
    & $keytool -exportcert -rfc -alias $KeyAlias -keystore $KeystorePath -storepass $StorePass > $pem
    Write-Host "ℹ Certificat exporté: $pem" -ForegroundColor Yellow
  } else {
    Write-Host "✗ Build terminé mais AAB introuvable." -ForegroundColor Red
  }
}
