# Infra Room : installe le programme de mesure Beszel (licence MIT) sur ce Windows, version fixe et verifiee.
# Il lit la memoire, le disque et le processeur. Il n'a pas acces a Docker et ne donne pas la main sur la machine.
# A lancer dans une fenetre PowerShell ouverte en administrateur. Meme role et memes mots que installer-beszel-mesurer.sh :
#   & ([scriptblock]::Create((irm <ce fichier>))) <adresse du hub> <code> <cle publique>
#     cas courant : cette machine appelle le hub ; rien n'ecoute
#     serveur etiquete dans Tailscale, qui n'a pas le droit d'appeler les autres : seul le hub peut l'interroger, sur l'adresse privee
#   … deplacer <nouvelle adresse du hub>   change seulement l'adresse appelee ; le code deja range ne bouge pas
#   … retirer                              retire tout
param([string]$a1 = '', [string]$a2 = '', [string]$a3 = '')
function Installer-Mesures([string]$a1, [string]$a2, [string]$a3) {
  $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $version = '0.21.2'; $nom = 'infra-room-mesures'; $port = 45876
  # Program Files : seul un administrateur peut y ecrire, donc personne ne peut remplacer le programme.
  $D = Join-Path $env:ProgramFiles $nom; $lanceur = Join-Path $D 'lancer.cmd'; $exe = Join-Path $D 'beszel-agent.exe'
  function Joindre([string]$h) { try { $null = Invoke-WebRequest -UseBasicParsing -TimeoutSec 20 "$h/infra-room/"; $true } catch { $false } }
  function Arreter {
    if (Get-ScheduledTask -TaskName $nom -ErrorAction SilentlyContinue) { Stop-ScheduledTask -TaskName $nom -ErrorAction SilentlyContinue }
    # Windows l'arrete parfois de lui-meme pendant qu'on le cherche : on regarde jusqu'a ce qu'il n'y soit plus.
    foreach ($i in 1..20) {
      $p = Get-Process beszel-agent -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }; if (-not $p) { return }
      $p | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 500
    }
    throw "le programme de mesure déjà installé ne s'arrête pas"
  }
  function Demarrer {
    Start-ScheduledTask -TaskName $nom; Start-Sleep 5
    if (-not (Get-Process beszel-agent -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe })) { throw 'le programme ne démarre pas' }
  }
  if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw "il faut les droits d'administrateur. Clic droit sur le bouton Démarrer, « Terminal (administrateur) », puis recolle la commande"
  }
  if ($a1 -eq 'retirer') {
    Arreter
    if (Get-ScheduledTask -TaskName $nom -ErrorAction SilentlyContinue) { Unregister-ScheduledTask -TaskName $nom -Confirm:$false }
    Get-NetFirewallRule -Name $nom -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    if (Test-Path -LiteralPath $D) { Remove-Item -LiteralPath $D -Recurse -Force }
    return "C'est retiré."
  }
  if ($a1 -eq 'deplacer') {
    if ($a2 -cnotmatch '^https://[a-z0-9:/.-]+$') { throw 'adresse du hub inattendue' }
    if (-not (Test-Path -LiteralPath $lanceur)) { throw "le programme de mesure n'est pas installé ici" }
    if (-not (Joindre $a2)) { throw "cette machine n'arrive pas à joindre $a2. Rien n'a été changé" }
    $t = [IO.File]::ReadAllText($lanceur); if ($t -notmatch 'set "HUB_URL=https://') { throw "réglage inattendu. Rien n'a été changé" }
    Arreter; [IO.File]::WriteAllText($lanceur, ($t -replace 'set "HUB_URL=[^"]*"', "set `"HUB_URL=$a2`"")); Demarrer
    return "C'est fait : les mesures partent maintenant vers $a2."
  }
  if (-not $a3) { throw 'il manque une partie de la commande' }
  if ($a1 -cnotmatch '^https://[a-z0-9:/.-]+$') { throw 'adresse du hub inattendue' }
  if ($a2 -notmatch '^[A-Za-z0-9-]+$' -or $a3 -notmatch '^[A-Za-z0-9+/=]+$') { throw 'commande mal recopiée' }
  $proc = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
  switch ($proc) {
    'AMD64' { $proc = 'amd64'; $somme = '34fd3ee015009fb511eb32c155082b03f76c50da71ca9a7daed161925894e0e0' }
    'ARM64' { $proc = 'arm64'; $somme = '9429bb9e1a40ab0faf0c72fbcbe663dc8d2b0f9bf388c5b788adfcc8eae7ee8a' }
    default { throw "processeur $proc non prévu" }
  }
  $prive = ''
  if (-not (Joindre $a1)) {
    $ts = (Get-Command tailscale -ErrorAction SilentlyContinue | Select-Object -First 1).Source; if (-not $ts) { $ts = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe' }
    try { $prive = [string](& $ts ip -4 | Select-Object -First 1) } catch { $prive = '' }
    if ($prive -notmatch '^[0-9.]{7,15}$') { throw "cette machine n'est pas connectée à Tailscale. Rien n'a été installé" }
    # L'etiquette est posee dans Tailscale par la personne : elle designe un serveur a sens unique. Sans elle, ne pas joindre Spark est une panne.
    if (((& $ts status --self --json --peers=false) -join '') -notmatch '"Tags"') { throw "cette machine n'arrive pas à joindre $a1. Rien n'a été installé" }
    Write-Host "Ce serveur n'appelle personne : c'est Spark qui viendra lire ses mesures."
  }
  $T = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString()); $null = New-Item -ItemType Directory $T
  try {
    Write-Host "Je télécharge Beszel $version…"
    try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 120 "https://github.com/henrygd/beszel/releases/download/v$version/beszel-agent_windows_$proc.zip" -OutFile "$T\a.zip" } catch { throw 'téléchargement impossible' }
    # Lu une seule fois : ce qui est verifie est ce qui est installe.
    $octets = [IO.File]::ReadAllBytes("$T\a.zip"); $vu = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($octets)).Replace('-', '').ToLower()
    if ($vu -ne $somme) { throw "le fichier reçu n'est pas celui attendu. Rien n'a été installé" }
    Arreter
    $null = New-Item -ItemType Directory -Force $D, "$D\donnees"
    # Administrateurs et Windows : tout. Le programme (« service local », un compte sans droits) : lire, et ecrire seulement dans « donnees ». Personne d'autre.
    $null = icacls $D /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' '*S-1-5-19:(OI)(CI)RX'; if ($LASTEXITCODE) { throw 'je ne peux pas protéger le dossier' }
    $null = icacls "$D\donnees" /grant:r '*S-1-5-19:(OI)(CI)M'; if ($LASTEXITCODE) { throw 'je ne peux pas protéger le dossier' }
    Add-Type -AssemblyName System.IO.Compression
    $z = New-Object IO.Compression.ZipArchive (New-Object IO.MemoryStream (, $octets))
    try { $f = $z.GetEntry('beszel-agent.exe'); $s = $f.Open(); $w = [IO.File]::Create($exe); try { $s.CopyTo($w) } finally { $w.Dispose(); $s.Dispose() } } finally { $z.Dispose() }
    $l = @('@echo off', "set `"KEY=ssh-ed25519 $a3`"", 'set "DATA_DIR=%~dp0donnees"')
    if ($prive) { $l += "set `"LISTEN=${prive}:$port`"" }
    else { [IO.File]::WriteAllText("$D\code", $a2); $l += "set `"HUB_URL=$a1`"", 'set "TOKEN_FILE=%~dp0code"', 'set "DISABLE_SSH=true"' }
    $l += '"%~dp0beszel-agent.exe" >nul 2>&1'
    [IO.File]::WriteAllText($lanceur, ($l -join "`r`n") + "`r`n")
    Get-NetFirewallRule -Name $nom -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    if ($prive) { $null = New-NetFirewallRule -Name $nom -DisplayName 'Mesures pour Infra Room (Beszel)' -Direction Inbound -Action Allow -Protocol TCP -LocalPort $port -LocalAddress $prive -Program $exe }
    # Au demarrage de Windows, puis un rappel toutes les 5 minutes, sans effet si le programme tourne deja.
    $quand = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 5)))
    $regles = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero)
    $null = Register-ScheduledTask -Force -TaskName $nom -Description 'Mesures pour Infra Room (Beszel)' -Trigger $quand -Settings $regles -Action (New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\cmd.exe" -Argument "/d /c `"`"$lanceur`"`"") -Principal (New-ScheduledTaskPrincipal -UserId 'S-1-5-19' -LogonType ServiceAccount -RunLevel Limited)
    Demarrer
  } finally { Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue }
  "C'est installé. La mesure arrive dans Infra Room d'ici une minute."
}
try { Write-Host (Installer-Mesures $a1 $a2 $a3) } catch { Write-Host "Arrêt : $($_.Exception.Message)" -ForegroundColor Yellow }
