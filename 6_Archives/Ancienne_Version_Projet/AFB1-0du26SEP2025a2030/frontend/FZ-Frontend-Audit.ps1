param([Parameter(Mandatory=$true)][string]$ProjectRoot)
$ErrorActionPreference="Stop"
function J($p){ if(Test-Path $p){ (Get-Content $p -Raw | ConvertFrom-Json) } }

$pkg = J (Join-Path $ProjectRoot "package.json")
$cap = J (Join-Path $ProjectRoot "capacitor.config.json")
$and = Join-Path $ProjectRoot "android"

$hasAndroid = Test-Path (Join-Path $and "app\build.gradle")
$capModule  = Test-Path (Join-Path $ProjectRoot "node_modules\@capacitor\android\capacitor\build.gradle")

$report = [ordered]@{
  PWD                     = $ProjectRoot
  NodeScriptsBuild        = $pkg.scripts.build
  PkgName                 = $pkg.name
  PkgDeps_capacitor       = ($pkg.dependencies.PSObject.Properties.Name | ?{$_ -like "@capacitor*"})
  Capacitor_appId         = $cap.appId
  Capacitor_appName       = $cap.appName
  Capacitor_server_url    = $cap.server.url
  AndroidFolderPresent    = $hasAndroid
  CapacitorAndroidModule  = $capModule
}
$report

if($hasAndroid){
  $appTxt = Get-Content (Join-Path $and "app\build.gradle") -Raw
  [pscustomobject]@{
    Android_has_android_block   = [bool]($appTxt -match 'android\s*\{(?s).*?\}')
    Android_packaging_inside    = [bool]($appTxt -match 'android(?s).*?packagingOptions\s*\{')
    Android_has_material112     = [bool]($appTxt -match 'com\.google\.android\.material:material:1\.12\.0')
    Android_has_capacitorModule = [bool]($appTxt -match "implementation\s+project\('?:capacitor-android'\)")
  }
}
