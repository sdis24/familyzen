param(
  [string]$AndroidDir = ".\1_Code_Source_Actif\android",
  [switch]$Fix,
  [switch]$Build
)

$ErrorActionPreference = "Stop"

function Info($m){ Write-Host "• $m" -ForegroundColor Cyan }
function Ok($m){ Write-Host "✓ $m" -ForegroundColor Green }
function Warn($m){ Write-Host "! $m" -ForegroundColor Yellow }
function Err($m){ Write-Host "× $m" -ForegroundColor Red }

# --- Localise fichiers clés
$AppDir  = Join-Path $AndroidDir "app"
$SrcMain = Join-Path $AppDir "src\main"
$Manifest= Join-Path $SrcMain "AndroidManifest.xml"

if (!(Test-Path $AndroidDir)) { Err "Dossier Android introuvable: $AndroidDir"; exit 1 }
if (!(Test-Path $AppDir))     { Err "Module app introuvable: $AppDir"; exit 1 }
if (!(Test-Path $Manifest))   { Err "AndroidManifest.xml introuvable: $Manifest"; exit 1 }

# --- build.gradle(.kts)
$GradleGroovy = Join-Path $AppDir "build.gradle"
$GradleKts    = Join-Path $AppDir "build.gradle.kts"
$GradleFile   = $(if (Test-Path $GradleGroovy) { $GradleGroovy } elseif (Test-Path $GradleKts) { $GradleKts } else { $null })
if (!$GradleFile) { Err "Aucun build.gradle dans $AppDir"; exit 1 }

$gradleText = Get-Content $GradleFile -Raw

# Récupère namespace et applicationId
$namespace = $null
$appId = $null
if ($GradleFile -like "*.kts") {
  if ($gradleText -match 'namespace\s*=\s*"([^"]+)"')     { $namespace = $Matches[1] }
  if ($gradleText -match 'applicationId\s*=\s*"([^"]+)"') { $appId     = $Matches[1] }
} else {
  if ($gradleText -match 'namespace\s+"([^"]+)"')         { $namespace = $Matches[1] }
  if ($gradleText -match 'applicationId\s+"([^"]+)"')     { $appId     = $Matches[1] }
}
if ($namespace) { Ok "namespace: $namespace" } else { Warn "namespace non trouvé dans $GradleFile" }
if ($appId)     { Ok "applicationId: $appId" } else { Warn "applicationId non trouvé dans $GradleFile" }

# --- Analyse Manifest
$xml = [xml](Get-Content $Manifest -Raw)
$actNode = $xml.manifest.application.activity | Where-Object {
  $_.GetAttribute("name","http://schemas.android.com/apk/res/android") -match "MainActivity$"
} | Select-Object -First 1

if (!$actNode) {
  Err "Aucune <activity> MainActivity trouvée dans le Manifest."
} else {
  $actName = $actNode.GetAttribute("name","http://schemas.android.com/apk/res/android")
  Ok "Manifest déclare l’activité: $actName"
}

# --- Package attendu (sans l'opérateur ??)
$expectedPkg = $null
if ($namespace) { $expectedPkg = $namespace }
elseif ($appId) { $expectedPkg = $appId }
else { $expectedPkg = "com.sdis24.familyzen"; Warn "Fallback du package: $expectedPkg" }

$expectedFqn = "$expectedPkg.MainActivity"
if ($actName -eq ".MainActivity") { $actName = $expectedFqn }

# --- Correction éventuelle du Manifest
if ($actNode -and $actName -ne $expectedFqn) {
  Warn "L’activité du Manifest ($actName) ≠ attendu ($expectedFqn)"
  if ($Fix) {
    $null = $actNode.SetAttribute("name","http://schemas.android.com/apk/res/android",$expectedFqn)
    $xml.Save($Manifest)
    Ok "Manifest mis à jour avec $expectedFqn"
  }
}

# --- Vérifie/crée MainActivity
$pkgPath  = $expectedPkg -replace '\.','\'
$JavaPath = Join-Path $SrcMain ("java\" + $pkgPath)
$KtFile   = Join-Path $JavaPath "MainActivity.kt"
$JavaFile = Join-Path $JavaPath "MainActivity.java"

$found = $false
if (Test-Path $KtFile) { Ok "MainActivity.kt présent: $KtFile"; $found = $true }
elseif (Test-Path $JavaFile) { Ok "MainActivity.java présent: $JavaFile"; $found = $true }
else {
  Warn "MainActivity absent dans $JavaPath"
  if ($Fix) {
    New-Item -ItemType Directory -Force -Path $JavaPath | Out-Null
@"
package $expectedPkg

import com.getcapacitor.BridgeActivity

class MainActivity : BridgeActivity()
"@ | Set-Content -Encoding UTF8 $KtFile
    Ok "MainActivity.kt créé."
    $found = $true
  }
}

# --- Plugins (signalement simple)
if ($gradleText -notmatch "com\.android\.application") { Warn "Plugin 'com.android.application' non détecté" } else { Ok "Plugin Android OK" }
if ((Test-Path $KtFile) -and $gradleText -notmatch "kotlin\.android") { Warn "Plugin 'org.jetbrains.kotlin.android' non détecté." } elseif (Test-Path $KtFile) { Ok "Plugin Kotlin OK" }

# --- Build + copie APK
if ($Build) {
  $root = Resolve-Path (Join-Path $AndroidDir "..\..") | Select-Object -ExpandProperty Path
  $ent  = Join-Path $root "FamilyZen_Entreprise"
  $prod = Join-Path $ent "10-PRODUCTION\Android"
  $arch = Join-Path $ent "30-ARCHIVES\Android"
  New-Item -EA 0 -ItemType Directory $prod | Out-Null
  New-Item -EA 0 -ItemType Directory $arch | Out-Null

  Info "Gradle build (assembleDebug)…"
  Push-Location $AndroidDir
  .\gradlew.bat clean assembleDebug
  Pop-Location

  $apkOut = Join-Path $AppDir "build\outputs\apk\debug"
  $apk = Get-ChildItem $apkOut -Filter "app-debug.apk" -Recurse | Select-Object -First 1
  if (!$apk) { Err "APK non trouvé dans $apkOut"; exit 1 }
  $stamp = Get-Date -Format "yyyyMMdd-HHmm"
  $dest1 = Join-Path $prod ("app-$stamp.apk")
  $dest2 = Join-Path $arch ("app-$stamp.apk")
  Copy-Item $apk.FullName $dest1
  Copy-Item $apk.FullName $dest2
  Ok "APK copié :"
  Write-Host "   PROD -> $dest1"
  Write-Host "   ARCH -> $dest2"
}

Ok "Audit terminé."
