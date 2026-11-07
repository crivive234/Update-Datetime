<#
.SYNOPSIS
    Configura idioma, formato regional, región, zona horaria y sincronización de hora
    de forma FORZADA y como valor PREDETERMINADO (usuario actual, sistema, pantalla de
    bienvenida, cuentas nuevas y cada usuario del dominio en cada inicio de sesión).
    NO reinicia el equipo: al terminar avisa que el reinicio debe hacerse manualmente.

.DESCRIPTION
    Orden de ejecución:
      0. Valida administrador y parámetros (formato regional y región) sin tocar nada.
      1. VERIFICACIÓN OBLIGATORIA del paquete de idioma. Si no queda ningún paquete de
         interfaz instalado y verificado, el script se detiene SIN hacer ningún cambio.
      2. Aplica idioma, formato regional y región al usuario actual, y luego los copia
         a la pantalla de bienvenida y al perfil predeterminado (usuarios nuevos).
      3. Registra la tarea 'AplicarRegionalPorUsuario', que se ejecuta al iniciar sesión
         cualquier usuario y vuelve a imponer los ajustes si el perfil o una GPO los
         cambiaron (solo modifica lo que difiere).
      4. Zona horaria y tarea de sincronización de hora.

.PARAMETER Zona
    'Bogota' (SA Pacific Standard Time) o 'Pacific' (Pacific Standard Time).

.PARAMETER IdiomaUI
    Idioma de la interfaz de Windows. Si no tiene paquete de interfaz se usa el idioma
    base (es-MX para es-*), siempre que este sí esté instalado y verificado.

.PARAMETER FormatoRegional
    Formato regional (fecha, hora, números, moneda) y configuración regional del
    sistema. Alias: -IdiomaRegion (compatibilidad con la versión anterior).

.PARAMETER Region
    País o región (ubicación). Código ISO de 2 letras (CO, US, MX, ...) o GeoID numérico.

.PARAMETER SinTareaPorUsuario
    No crea la tarea que reimpone los ajustes en cada inicio de sesión.

.NOTES
    Ejecutar como Administrador. Requiere internet / Windows Update para descargar el
    paquete de idioma si no está instalado.
    Log del equipo : %ProgramData%\update-datetime.log
    Log por usuario: %LOCALAPPDATA%\update-datetime-usuario.log

    Códigos de salida:
      0 = OK | 1 = sin permisos o parámetros inválidos
      2 = paquete de idioma NO verificado (no se hizo ningún cambio)
      3 = terminó, pero con errores (revisar el log)
#>
#Requires -Version 5.1
param (
    [ValidateSet('Pacific', 'Bogota')]
    [string]$Zona = 'Bogota',

    [string]$IdiomaUI = 'es-CO',

    [Alias('IdiomaRegion')]
    [string]$FormatoRegional = 'es-CO',

    [string]$Region = 'CO',

    [switch]$SinTareaPorUsuario
)

$ProgressPreference = 'SilentlyContinue'
$script:Errores = 0
$logFile = Join-Path $env:ProgramData 'update-datetime.log'
$dirApp = Join-Path $env:ProgramData 'update-datetime'
$rutaScriptUsuario = Join-Path $dirApp 'aplicar-usuario.ps1'

# ---------------------------------------------------------------------------
# Script que se aplica a CADA usuario (lo ejecuta este script una vez y luego la
# tarea programada en cada inicio de sesión). Idempotente: solo cambia lo que difiere.
# ---------------------------------------------------------------------------
$scriptUsuario = @'
<#
    Aplica idioma, formato regional y ubicación al usuario que ejecuta este script.
    Generado por update-datetime.ps1. No editar: se sobrescribe al volver a ejecutarlo.
#>
param (
    [Parameter(Mandatory)][string]$IdiomaUI,
    [Parameter(Mandatory)][string]$UIEfectivo,
    [Parameter(Mandatory)][string]$Cultura,
    [Parameter(Mandatory)][int]$GeoId
)

$ErrorActionPreference = 'Stop'
$logFile = Join-Path $env:LOCALAPPDATA 'update-datetime-usuario.log'
$errores = 0

function Write-LogU {
    param([string]$Mensaje, [string]$Nivel = 'INFO')
    $linea = '{0} [{1}] [{2}] {3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Nivel, $env:USERNAME, $Mensaje
    Write-Host $linea
    try { Add-Content -Path $logFile -Value $linea -Encoding UTF8 } catch {}
}

function Invoke-PasoU {
    param([string]$Nombre, [scriptblock]$Accion)
    try {
        & $Accion | Out-Null
        Write-LogU $Nombre 'OK'
    } catch {
        $script:errores++
        Write-LogU "$Nombre -> $($_.Exception.Message)" 'ERROR'
    }
}

function Get-EstadoUsuario {
    $ui = $null
    try { $ui = Get-WinUILanguageOverride } catch {}
    $reg = Get-ItemProperty -Path 'HKCU:\Control Panel\International' -ErrorAction SilentlyContinue
    $geo = Get-ItemProperty -Path 'HKCU:\Control Panel\International\Geo' -ErrorAction SilentlyContinue
    [pscustomobject]@{
        Idiomas = @(Get-WinUserLanguageList | ForEach-Object { $_.LanguageTag })
        Cultura = "$($reg.LocaleName)"
        GeoId   = if ($geo -and $geo.Nation) { [int]$geo.Nation } else { -1 }
        UI      = "$($ui.Name)"
    }
}

# Directivas (GPO) que pueden volver a cambiar estos ajustes: solo se informan.
$rutasPolitica = @(
    'HKLM:\SOFTWARE\Policies\Microsoft\MUI\Settings',
    'HKLM:\SOFTWARE\Policies\Microsoft\Control Panel\International',
    'HKLM:\SOFTWARE\Policies\Microsoft\Control Panel\Desktop',
    'HKCU:\Software\Policies\Microsoft\Control Panel\Desktop',
    'HKCU:\Software\Policies\Microsoft\Control Panel\International'
)
foreach ($ruta in $rutasPolitica) {
    if (Test-Path -LiteralPath $ruta) {
        $props = (Get-ItemProperty -LiteralPath $ruta).PSObject.Properties |
                 Where-Object { $_.Name -notlike 'PS*' } |
                 ForEach-Object { '{0}={1}' -f $_.Name, ($_.Value -join ',') }
        if ($props) {
            Write-LogU "Directiva detectada en $ruta ($($props -join '; ')). Una GPO puede revertir estos ajustes." 'WARN'
        }
    }
}

Write-LogU "Inicio. Idioma=$IdiomaUI | UI=$UIEfectivo | Formato=$Cultura | GeoId=$GeoId"
$e = Get-EstadoUsuario

# 1. Lista de idiomas: el primero debe ser $IdiomaUI; se conservan los idiomas extra del usuario
$deseados  = @($IdiomaUI, $UIEfectivo) | Select-Object -Unique
$faltantes = @($deseados | Where-Object { $e.Idiomas -notcontains $_ })
if ($e.Idiomas[0] -ne $IdiomaUI -or $faltantes.Count -gt 0) {
    Invoke-PasoU "Lista de idiomas ($($deseados -join ', '))" {
        $lista = New-WinUserLanguageList -Language $IdiomaUI
        foreach ($t in ($deseados | Select-Object -Skip 1)) { $null = $lista.Add($t) }
        foreach ($t in $e.Idiomas) { if ($lista.LanguageTag -notcontains $t) { $null = $lista.Add($t) } }
        Set-WinUserLanguageList $lista -Force
    }
}

# 2. Que Windows NO recalcule el formato regional a partir de la lista de idiomas
Invoke-PasoU 'Formato regional independiente de la lista de idiomas' {
    Set-WinCultureFromLanguageListOptOut -OptOut $true
}

# 3. Formato regional, región e idioma de interfaz (solo si difieren)
$e = Get-EstadoUsuario
if ($e.Cultura -ne $Cultura) {
    Invoke-PasoU "Formato regional ($Cultura)" { Set-Culture -CultureInfo $Cultura }
}
if ($e.GeoId -ne $GeoId) {
    Invoke-PasoU "Ubicación (GeoID $GeoId)" { Set-WinHomeLocation -GeoId $GeoId }
}
if ($e.UI -ne $UIEfectivo) {
    Invoke-PasoU "Idioma de la interfaz ($UIEfectivo)" { Set-WinUILanguageOverride -Language $UIEfectivo }
}

# 4. Comprobación final
$f = Get-EstadoUsuario
Write-LogU ("Estado: Idiomas={0} | Formato={1} | GeoId={2} | UI={3}" -f ($f.Idiomas -join ','), $f.Cultura, $f.GeoId, $f.UI)
if ($f.Cultura -ne $Cultura) { Write-LogU "Formato regional actual '$($f.Cultura)' != '$Cultura' (puede requerir cerrar sesión)." 'WARN' }
if ($f.GeoId -ne $GeoId)     { Write-LogU "GeoID actual '$($f.GeoId)' != '$GeoId'." 'WARN' }
if ($f.UI -ne $UIEfectivo)   { Write-LogU "Idioma de interfaz actual '$($f.UI)' != '$UIEfectivo' (se aplica al volver a iniciar sesión)." 'WARN' }

if ($errores -gt 0) { exit 3 } else { exit 0 }
'@

# ---------------------------------------------------------------------------
# Funciones auxiliares
# ---------------------------------------------------------------------------
function Write-Log {
    param(
        [string]$Mensaje,
        [ValidateSet('INFO', 'OK', 'WARN', 'ERROR')][string]$Nivel = 'INFO'
    )
    if ($Nivel -eq 'ERROR') { $script:Errores++ }
    $color = switch ($Nivel) { 'OK' { 'Green' } 'WARN' { 'Yellow' } 'ERROR' { 'Red' } default { 'Cyan' } }
    $linea = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Nivel, $Mensaje
    Write-Host $linea -ForegroundColor $color
    try { Add-Content -Path $logFile -Value $linea -Encoding UTF8 } catch {}
}

function Invoke-Paso {
    # Ejecuta una acción, registra el resultado y NO oculta los errores.
    param([string]$Nombre, [scriptblock]$Accion)
    $ErrorActionPreference = 'Stop'
    try {
        & $Accion | Out-Null
        Write-Log "$Nombre" 'OK'
    } catch {
        Write-Log "$Nombre -> $($_.Exception.Message)" 'ERROR'
    }
}

function Resolve-GeoId {
    # Acepta un GeoID numérico o un código ISO de país (CO, US, MX...).
    param([string]$Valor)
    if ($Valor -match '^\d+$') { return [int]$Valor }
    return [System.Globalization.RegionInfo]::new($Valor.Trim().ToUpper()).GeoId
}

function Test-PaqueteIdioma {
    # $true solo si el PAQUETE de idioma (interfaz) está instalado.
    # Que el idioma aparezca en Get-InstalledLanguage no basta: también lista
    # idiomas que solo existen como teclado/entrada (LanguagePacks = None).
    param([string]$Id)
    $lang = Get-InstalledLanguage -Language $Id -ErrorAction SilentlyContinue
    if (-not $lang) { return $false }
    return (@($lang.LanguagePacks | Where-Object { "$_" -ne 'None' }).Count -gt 0)
}

function Install-PaqueteIdioma {
    param([string]$Id)

    if (-not (Get-Command Install-Language -ErrorAction SilentlyContinue) -or
        -not (Get-Command Get-InstalledLanguage -ErrorAction SilentlyContinue)) {
        Write-Log "Install-Language / Get-InstalledLanguage no están disponibles (requiere Windows 10 21H2+ o Windows 11): no se puede verificar el paquete '$Id'." 'ERROR'
        return $false
    }

    if (Test-PaqueteIdioma $Id) {
        Write-Log "Paquete de idioma '$Id' ya instalado. Se omite la instalación." 'OK'
        return $true
    }

    Write-Log "Paquete de idioma '$Id' NO instalado. Descargando e instalando (puede tardar varios minutos)..."
    try {
        Install-Language -Language $Id -ErrorAction Stop | Out-Null
    } catch {
        Write-Log "Install-Language '$Id' falló: $($_.Exception.Message)" 'ERROR'
        return $false
    }

    # Verificar que realmente quedó instalado
    if (Test-PaqueteIdioma $Id) {
        Write-Log "Paquete de idioma '$Id' instalado y verificado." 'OK'
        return $true
    }

    Write-Log "Install-Language '$Id' no devolvió error pero el paquete aún no figura instalado (puede completarse tras el reinicio)." 'WARN'
    return $false
}

function Install-CapacidadBasica {
    # Language.Basic (teclado, corrector, etc.) con comprobación previa y posterior.
    param([string]$Id)
    $cap = "Language.Basic~~~$Id~0.0.1.0"

    try {
        $feature = Get-WindowsCapability -Online -Name $cap -ErrorAction Stop
    } catch {
        Write-Log "No se pudo consultar la capacidad '$cap': $($_.Exception.Message)" 'WARN'
        return
    }

    if ($feature.State -eq 'Installed') {
        Write-Log "Capacidad '$cap' ya instalada." 'OK'
        return
    }

    Write-Log "Instalando capacidad '$cap'..."
    try {
        Add-WindowsCapability -Online -Name $cap -ErrorAction Stop | Out-Null
        $estado = (Get-WindowsCapability -Online -Name $cap -ErrorAction Stop).State
        if ($estado -eq 'Installed') {
            Write-Log "Capacidad '$cap' instalada." 'OK'
        } else {
            Write-Log "Capacidad '$cap' quedó en estado '$estado' (puede requerir reinicio)." 'WARN'
        }
    } catch {
        Write-Log "Add-WindowsCapability '$cap' falló: $($_.Exception.Message)" 'ERROR'
    }
}

# ---------------------------------------------------------------------------
# 0. Validaciones previas (no se modifica nada todavía)
# ---------------------------------------------------------------------------
$esAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
           ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $esAdmin) {
    Write-Log "Este script debe ejecutarse como Administrador." 'ERROR'
    exit 1
}

$culturasValidas = [System.Globalization.CultureInfo]::GetCultures([System.Globalization.CultureTypes]::SpecificCultures) |
                   ForEach-Object Name
if ($culturasValidas -notcontains $FormatoRegional) {
    Write-Log "Formato regional '$FormatoRegional' no es válido (ejemplos: es-CO, es-MX, en-US)." 'ERROR'
    exit 1
}

try {
    $geoId = Resolve-GeoId $Region
} catch {
    Write-Log "Región '$Region' no válida. Use un código ISO de 2 letras (CO, US, MX...) o un GeoID numérico." 'ERROR'
    exit 1
}

Write-Log "Inicio. Zona=$Zona | IdiomaUI=$IdiomaUI | FormatoRegional=$FormatoRegional | Region=$Region (GeoID $geoId)"

# ---------------------------------------------------------------------------
# 1. VERIFICACIÓN OBLIGATORIA del paquete de idioma (bloqueante)
#    Si no hay un paquete de interfaz verificado, el script termina aquí sin
#    haber cambiado ningún ajuste de idioma, región, hora ni tareas.
# ---------------------------------------------------------------------------
Write-Log "Verificando paquetes de idioma (obligatorio antes de aplicar cambios)..."

# Para es-CO el idioma base de interfaz de Windows suele ser es-MX (Latinoamérica)
$IdiomaCore = if ($IdiomaUI -match '^es-') { 'es-MX' } else { $IdiomaUI }
$idiomasAInstalar = @($IdiomaUI, $IdiomaCore) | Select-Object -Unique

$instalado = @{}
foreach ($id in $idiomasAInstalar) {
    $instalado[$id] = Install-PaqueteIdioma -Id $id
}

# Primer idioma de la lista (IdiomaUI, luego el base) que tenga paquete de interfaz verificado
$uiEfectivo = $idiomasAInstalar | Where-Object { $instalado[$_] } | Select-Object -First 1

if (-not $uiEfectivo) {
    Write-Log ("ABORTADO: ningún paquete de idioma de interfaz quedó verificado (probados: {0}). " -f ($idiomasAInstalar -join ', ') +
               "NO se realizó ningún cambio. Si el equipo usa WSUS o no llega a Windows Update, habilite la directiva " +
               "'Specify settings for optional component installation and component repair' o instale el paquete " +
               "manualmente y vuelva a ejecutar el script.") 'ERROR'
    exit 2
}

if ($uiEfectivo -ne $IdiomaUI) {
    Write-Log "Sin paquete de interfaz para '$IdiomaUI'. Se usará '$uiEfectivo' como idioma de pantalla." 'WARN'
}
Write-Log "Verificación superada. Idioma de interfaz efectivo: $uiEfectivo" 'OK'

foreach ($id in $idiomasAInstalar) {
    if ($instalado[$id]) { Install-CapacidadBasica -Id $id }
}

# ---------------------------------------------------------------------------
# 2. Aplicar al usuario actual y copiar a pantalla de bienvenida / cuentas nuevas
# ---------------------------------------------------------------------------
Invoke-Paso "Preparar script de aplicación por usuario ($rutaScriptUsuario)" {
    New-Item -ItemType Directory -Path $dirApp -Force | Out-Null
    [System.IO.File]::WriteAllText($rutaScriptUsuario, $scriptUsuario, (New-Object System.Text.UTF8Encoding $true))
    # SYSTEM y Administradores: control total. Usuarios: solo lectura/ejecución.
    & icacls.exe $dirApp /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls devolvió el código $LASTEXITCODE" }
}

Invoke-Paso "Idioma, formato regional y región del usuario actual ($env:USERNAME)" {
    & $rutaScriptUsuario -IdiomaUI $IdiomaUI -UIEfectivo $uiEfectivo -Cultura $FormatoRegional -GeoId $geoId
    if ($LASTEXITCODE -ne 0) { throw "El script de usuario terminó con código $LASTEXITCODE (ver %LOCALAPPDATA%\update-datetime-usuario.log)" }
}

Invoke-Paso "Configuración regional del sistema ($FormatoRegional)" {
    Set-WinSystemLocale -SystemLocale $FormatoRegional
}

if (Get-Command Set-SystemPreferredUILanguage -ErrorAction SilentlyContinue) {
    Invoke-Paso "Idioma de interfaz predeterminado del sistema ($uiEfectivo)" {
        Set-SystemPreferredUILanguage -Language $uiEfectivo
    }
} else {
    Write-Log "Set-SystemPreferredUILanguage no está disponible: no se pudo fijar el idioma de interfaz predeterminado del sistema." 'WARN'
}

# Debe ir DESPUÉS de aplicar los ajustes al usuario actual: copia ESOS ajustes
Invoke-Paso "Copiar ajustes a pantalla de bienvenida y cuentas nuevas (perfil predeterminado)" {
    Copy-UserInternationalSettingsToSystem -WelcomeScreen $true -NewUser $true
}

# ---------------------------------------------------------------------------
# 3. Tarea de inicio de sesión: reimpone los ajustes a CUALQUIER usuario del dominio
# ---------------------------------------------------------------------------
if ($SinTareaPorUsuario) {
    Write-Log "Se omitió la tarea por usuario (-SinTareaPorUsuario): los usuarios existentes conservarán su configuración actual." 'WARN'
} else {
    $argUsuario = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$rutaScriptUsuario`" " +
                  "-IdiomaUI $IdiomaUI -UIEfectivo $uiEfectivo -Cultura $FormatoRegional -GeoId $geoId"

    Invoke-Paso "Registrar tarea 'AplicarRegionalPorUsuario' (cada inicio de sesión)" {
        $t = New-ScheduledTaskTrigger -AtLogOn
        $t.Delay = 'PT30S'   # deja terminar el procesamiento de GPO / perfil al iniciar sesión
        $action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $argUsuario
        $principal = New-ScheduledTaskPrincipal -GroupId 'BUILTIN\Users' -RunLevel Limited
        $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
                                                  -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
        Register-ScheduledTask -TaskName 'AplicarRegionalPorUsuario' -Action $action -Trigger $t -Principal $principal -Settings $settings -Force
    }
}

# ---------------------------------------------------------------------------
# 4. Zona horaria y tarea programada de sincronización
# ---------------------------------------------------------------------------
$tzId = if ($Zona -eq 'Pacific') { 'Pacific Standard Time' } else { 'SA Pacific Standard Time' }

# Comillas simples dentro del comando para no chocar con el encapsulado de $actionArgument.
# ClearCachedData: tras cambiar la zona, el proceso sigue usando la zona anterior en caché
# y Set-Date podría fijar una hora desfasada.
$comando = "try { Set-TimeZone -Id '$tzId' -ErrorAction Stop; [TimeZoneInfo]::ClearCachedData() } catch {}; for (`$i=0; `$i -lt 5; `$i++) { try { `$w = Invoke-WebRequest -Uri 'https://www.google.com' -Method Head -UseBasicParsing -TimeoutSec 5; Set-Date ([DateTime]`$w.Headers.Date); break } catch { Start-Sleep -Seconds 5 } }"
$actionArgument = "-NoProfile -WindowStyle Hidden -Command `"$comando`""

Invoke-Paso "Registrar tarea 'SincronizarHoraGoogle'" {
    $t = New-ScheduledTaskTrigger -AtLogOn
    $t.Delay = 'PT20S'
    $action    = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $actionArgument
    $principal = New-ScheduledTaskPrincipal -UserId "NT AUTHORITY\SYSTEM" -LogonType ServiceAccount -RunLevel Highest
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
    Register-ScheduledTask -TaskName "SincronizarHoraGoogle" -Action $action -Trigger $t -Principal $principal -Settings $settings -Force
}

Invoke-Paso "Ejecutar tarea de sincronización ahora" { Start-ScheduledTask -TaskName "SincronizarHoraGoogle" }
Start-Sleep -Seconds 5

# ---------------------------------------------------------------------------
# 5. Fin: el reinicio se hace manualmente
# ---------------------------------------------------------------------------
Write-Host ""
if ($script:Errores -gt 0) {
    Write-Log "Terminó con $($script:Errores) error(es). Revise $logFile" 'WARN'
}
Write-Log "Configuración terminada. REINICIE EL EQUIPO MANUALMENTE para aplicar idioma, configuración regional del sistema y hora. Los demás usuarios recibirán los ajustes en su próximo inicio de sesión (la interfaz cambia en el inicio siguiente)." 'WARN'

if ($script:Errores -gt 0) { exit 3 }
