param(
  [Parameter(Mandatory=$true)][string]$ProjectRoot,
  [Parameter(Mandatory=$true)][string]$Keystore,                 # chemin du .jks/.keystore historique
  [string]$ExpectedSHA1 = "F5:29:C6:F9:EF:FC:3D:12:F4:B1:5A:D7:56:B7:1A:8B:D9:13:23:CE",
  [switch]$Build
)

$ErrorActionPreference="Stop"
function W([string]$p,[string]$t){ $enc = New-Object System.Text.UTF8Encoding($false); [IO.File]::WriteAllText($p,$t,$enc) }

# --- prérequis
if(-not (Get-Command keytool -ErrorAction SilentlyContinue)){ throw "keytool introuvable (installe JDK 17 et vérifie JAVA_HOME/PATH)." }
if(-not $env:FZ_STORE_PWD -or -not $env:FZ_KEY_PWD){ throw "Définis FZ_STORE_PWD et FZ_KEY_PWD pour cette session." }

$AND   = Join-Path $ProjectRoot "android"
$APP   = Join-Path $AND "app\build.gradle"
$KSdst = Join-Path $AND "keystore\upload_keystore.jks"
if(!(Test-Path $APP)){ throw "Introuvable: $APP (exécute d'abord npm i && npx cap sync android)" }

# --- 1) Trouver l'alias et vérifier le SHA1 du keystore historique
$aliases = (& keytool -list -v -keystore $Keystore -storepass $env:FZ_STORE_PWD 2>$null | Select-String '^Alias name').Line |
           ForEach-Object{ $_.Split(':')[-1].Trim() } | Sort-Object -Unique
if(!$aliases){ throw "Aucun alias trouvé dans $Keystore (mot de passe ?)" }

$match = $null
foreach($a in $aliases){
  try{
    $sha1 = (& keytool -list -v -keystore $Keystore -alias $a -storepass $env:FZ_STORE_PWD -keypass $env:FZ_KEY_PWD 2>$null |
            Select-String 'SHA1:').Line.Split(':',2)[1].Trim().ToUpper()
    if($sha1 -eq $ExpectedSHA1){ $match = [pscustomobject]@{ Alias=$a; SHA1=$sha1 }; break }
  }catch{}
}
if(!$match){ throw "Le keystore '$Keystore' ne correspond pas au SHA1 attendu ($ExpectedSHA1). Vérifie chemin/mots de passe." }
Write-Host ("✔ Keystore confirmé → alias '{0}', SHA1 {1}" -f $match.Alias,$match.SHA1) -ForegroundColor Green

# --- 2) Copie dans le projet (chemin stable)
$dstDir = Split-Path $KSdst -Parent
if(!(Test-Path $dstDir)){ New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
Copy-Item $Keystore $KSdst -Force

# --- 3) Patch léger du build.gradle (chemin + alias)
$app = Get-Content $APP -Raw
$app = $app -replace 'storeFile\s+file\([^)]+\)','storeFile file\("..\?/keystore/upload_keystore.jks"\)'   # accepte ../ ou ..\/
$app = $app -replace 'keyAlias\s+"[^"]+"',"keyAlias `"$($match.Alias)`""
W $APP $app
Write-Host "✔ app/build.gradle mis à jour (chemin keystore + alias)" -ForegroundColor Green

# --- 4) Build + vérif du bundle
if($Build){
  Push-Location $AND
  try{
    .\gradlew --no-daemon clean :app:bundleRelease
    $AAB = Join-Path $AND "app\build\outputs\bundle\release\app-release.aab"
    if(!(Test-Path $AAB)){ throw "AAB non généré" }
    $sha1Aab = (& keytool -printcert -jarfile $AAB 2>$null | Select-String 'SHA1:').Line.Split(':',2)[1].Trim().ToUpper()
    Get-Item $AAB | Select FullName,@{n='SizeMB';e={[math]::Round($_.Length/1MB,2)}},LastWriteTime | Format-List
    if($sha1Aab -eq $ExpectedSHA1){
      Write-Host ("✔ AAB signé avec la bonne clé (SHA1 {0})" -f $sha1Aab) -ForegroundColor Green
    }else{
      Write-Host ("✖ AAB SHA1 {0} ≠ attendu {1}" -f $sha1Aab,$ExpectedSHA1) -ForegroundColor Red
    }
  } finally { Pop-Location }
}
