<#
.SYNOPSIS
    Configura idioma, región, zona horaria y sincronización de hora.
    NO reinicia el equipo: al terminar avisa que el reinicio debe hacerse
    manualmente para que se apliquen todos los cambios.

.NOTES
    Ejecutar como Administrador. Requiere internet / Windows Update para
    descargar el paquete de idioma. Log en %ProgramData%\update-datetime.log
#>
param (
    [ValidateSet('Pacific', 'Bogota')]
    [string]$Zona = 'Bogota',

    [string]$IdiomaUI = 'es-CO',
    [string]$IdiomaRegion = 'es-CO'
)

$ProgressPreference = 'SilentlyContinue'
$logFile = Join-Path $env:ProgramData 'update-datetime.log'

# ---------------------------------------------------------------------------
# Funciones auxiliares
# ---------------------------------------------------------------------------
function Write-Log {
    param(
        [string]$Mensaje,
        [ValidateSet('INFO', 'OK', 'WARN', 'ERROR')][string]$Nivel = 'INFO'
    )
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

    if (-not (Get-Command Install-Language -ErrorAction SilentlyContinue)) {
        Write-Log "Install-Language no está disponible (requiere Windows 10 21H2+ o Windows 11)." 'ERROR'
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
        Write-Log "Paquete de idioma '$Id' instalado correctamente." 'OK'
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
# 0. Validar permisos de administrador
# ---------------------------------------------------------------------------
$esAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
           ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $esAdmin) {
    Write-Log "Este script debe ejecutarse como Administrador." 'ERROR'
    exit 1
}

Write-Log "Inicio. Zona=$Zona | IdiomaUI=$IdiomaUI | IdiomaRegion=$IdiomaRegion"

# ---------------------------------------------------------------------------
# 1. Instalar paquetes de idioma (con comprobación de si ya existen)
# ---------------------------------------------------------------------------
# Para es-CO el idioma base de interfaz de Windows suele ser es-MX (Latinoamérica)
$IdiomaCore = if ($IdiomaUI -match '^es-') { 'es-MX' } else { $IdiomaUI }
$idiomasAInstalar = @($IdiomaUI, $IdiomaCore) | Select-Object -Unique

$instalado = @{}
foreach ($id in $idiomasAInstalar) {
    $instalado[$id] = Install-PaqueteIdioma -Id $id
    Install-CapacidadBasica -Id $id
}

# Si el idioma pedido no tiene paquete de interfaz, usar el idioma base como pantalla
$uiEfectivo = $IdiomaUI
if (-not $instalado[$IdiomaUI] -and $instalado[$IdiomaCore]) {
    Write-Log "Sin paquete de interfaz para '$IdiomaUI'. Se usará '$IdiomaCore' como idioma de pantalla." 'WARN'
    $uiEfectivo = $IdiomaCore
}

# ---------------------------------------------------------------------------
# 2. Configurar idioma, interfaz, región y forzar Colombia (GeoID 57)
# ---------------------------------------------------------------------------
$geoId = 57

Invoke-Paso "Lista de idiomas del usuario" {
    $LanguageList = New-WinUserLanguageList -Language $IdiomaUI
    if ($uiEfectivo -ne $IdiomaUI) { $null = $LanguageList.Add($uiEfectivo) }
    Set-WinUserLanguageList $LanguageList -Force
}
Invoke-Paso "Idioma de la interfaz ($uiEfectivo)"  { Set-WinUILanguageOverride -Language $uiEfectivo }
Invoke-Paso "Formato regional ($IdiomaRegion)"     { Set-Culture -CultureInfo $IdiomaRegion }
Invoke-Paso "Configuración regional del sistema"   { Set-WinSystemLocale -SystemLocale $IdiomaRegion }
Invoke-Paso "Ubicación (GeoID $geoId)"             { Set-WinHomeLocation -GeoId $geoId }
Invoke-Paso "Copiar ajustes a pantalla de bienvenida y nuevos usuarios" {
    Copy-UserInternationalSettingsToSystem -WelcomeScreen $true -NewUser $true
}

# ---------------------------------------------------------------------------
# 3. Zona horaria y tarea programada de sincronización
# ---------------------------------------------------------------------------
$tzId = if ($Zona -eq 'Pacific') { 'Pacific Standard Time' } else { 'SA Pacific Standard Time' }

# Comillas simples dentro del comando para no chocar con el encapsulado de $actionArgument
$comando = "try { Set-TimeZone -Id '$tzId' -ErrorAction Stop } catch {}; for (`$i=0; `$i -lt 5; `$i++) { try { `$w = Invoke-WebRequest -Uri 'https://www.google.com' -Method Head -UseBasicParsing -TimeoutSec 5; Set-Date ([DateTime]`$w.Headers.Date); break } catch { Start-Sleep -Seconds 5 } }"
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
# 4. Fin: el reinicio se hace manualmente
# ---------------------------------------------------------------------------
Write-Host ""
Write-Log "Configuración terminada. REINICIE EL EQUIPO MANUALMENTE para aplicar los cambios de idioma, región y hora." 'WARN'
