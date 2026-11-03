# 1. Forzar codificación UTF-8 para corregir las tildes en la consola
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$RutaArchivo = Read-Host "Introduce la ruta del archivo de equipos"
if (-not (Test-Path $RutaArchivo)) { Write-Warning "Archivo no encontrado: $RutaArchivo"; exit }

$listaEquipos = @(Get-Content $RutaArchivo | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
Write-Host "`nConsultando $($listaEquipos.Count) equipos. Por favor espera...`n" -ForegroundColor Cyan

# ---------------------------------------------------------------------------
# Funciones auxiliares
# ---------------------------------------------------------------------------

# Convierte el Locale del equipo (hexadecimal, p. ej. "0409") en una cultura de .NET
function Get-CulturaEquipo {
    param([string]$Locale)
    try   { [System.Globalization.CultureInfo]::GetCultureInfo([Convert]::ToInt32($Locale.Trim(), 16)) }
    catch { [System.Globalization.CultureInfo]::InvariantCulture }
}

# Convierte minutos de desfase en texto: -300 -> "UTC-05:00"
function Format-OffsetUTC {
    param([int]$Minutos)
    $signo = if ($Minutos -lt 0) { '-' } else { '+' }
    $ts    = [TimeSpan]::FromMinutes([Math]::Abs($Minutos))
    'UTC{0}{1:00}:{2:00}' -f $signo, $ts.Hours, $ts.Minutes
}

# Ancho máximo de una lista de textos (para alinear columnas)
function Get-Ancho {
    param([string[]]$Valores)
    ($Valores | ForEach-Object { $_.Length } | Measure-Object -Maximum).Maximum
}

# Imprime una fila con columnas alineadas
function Write-Fila {
    param([string[]]$Valores, [int[]]$Anchos, [string]$Color = 'White')
    $partes = for ($i = 0; $i -lt $Valores.Count; $i++) { $Valores[$i].PadRight($Anchos[$i]) }
    Write-Host ('  ' + ($partes -join '  ')) -ForegroundColor $Color
}

# ---------------------------------------------------------------------------
# Recolección de datos
# ---------------------------------------------------------------------------
$reporteFinal = foreach ($equipo in $listaEquipos) {
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ComputerName $equipo -ErrorAction Stop
        $tz = Get-CimInstance -ClassName Win32_TimeZone        -ComputerName $equipo -ErrorAction Stop

        $nombreIdioma = try { [System.Globalization.CultureInfo]::GetCultureInfo([int]$os.OSLanguage).DisplayName } catch { "Desconocido" }

        # 2. Validaciones de respaldo en caso de que la propiedad Caption venga vacía
        $zona = $tz.Caption
        if ([string]::IsNullOrWhiteSpace($zona)) { $zona = $tz.StandardName }
        if ([string]::IsNullOrWhiteSpace($zona)) { $zona = $tz.Description }

        # 3. Desfase actual contra UTC (ya incluye el horario de verano si está activo)
        $offsetMin = [int]$os.CurrentTimeZone

        # 4. El formato de fecha/hora depende de la configuración regional (Locale) de cada equipo
        $cultura = Get-CulturaEquipo -Locale $os.Locale
        $fmt     = $cultura.DateTimeFormat
        $patron  = "$($fmt.ShortDatePattern) $($fmt.LongTimePattern)"

        [PSCustomObject]@{
            Equipo      = $equipo.Trim().ToUpper()
            Estado      = "EN LINEA"
            ZonaHoraria = $zona
            OffsetMin   = $offsetMin
            UTC         = Format-OffsetUTC $offsetMin
            Idioma      = $nombreIdioma
            Formato     = $patron
            FechaHora   = $os.LocalDateTime.ToString($patron, $cultura)
        }
    }
    catch {
        [PSCustomObject]@{
            Equipo      = $equipo.Trim().ToUpper()
            Estado      = "SIN CONEXION"
            ZonaHoraria = "---"
            OffsetMin   = 0
            UTC         = "---"
            Idioma      = "---"
            Formato     = "---"
            FechaHora   = "---"
        }
    }
}

# ---------------------------------------------------------------------------
# Presentación: agrupado por zona horaria
# ---------------------------------------------------------------------------
$todos       = @($reporteFinal)
$enLinea     = @($todos | Where-Object { $_.Estado -eq 'EN LINEA' })
$sinConexion = @($todos | Where-Object { $_.Estado -ne 'EN LINEA' })

$titulos = 'EQUIPO', 'ESTADO', 'IDIOMA', 'FORMATO DE FECHA', 'FECHA Y HORA'
$anchos  = @(
    Get-Ancho (@($titulos[0]) + @($todos | ForEach-Object { $_.Equipo }))
    Get-Ancho (@($titulos[1]) + @($todos | ForEach-Object { $_.Estado }))
    Get-Ancho (@($titulos[2]) + @($todos | ForEach-Object { $_.Idioma }))
    Get-Ancho (@($titulos[3]) + @($todos | ForEach-Object { $_.Formato }))
    Get-Ancho (@($titulos[4]) + @($todos | ForEach-Object { $_.FechaHora }))
)
$lineaAncha = '=' * 70
$lineaFina  = '  ' + ('-' * (($anchos | Measure-Object -Sum).Sum + 2 * ($anchos.Count - 1)))

Write-Host $lineaAncha -ForegroundColor Yellow
Write-Host "                    REPORTE DE SISTEMAS" -ForegroundColor Yellow
Write-Host $lineaAncha -ForegroundColor Yellow
Write-Host ""
Write-Fila -Valores $titulos -Anchos $anchos -Color Yellow
Write-Host $lineaFina -ForegroundColor DarkGray

# 5. Un bloque por cada zona horaria (ordenadas de oeste a este)
$zonas = $enLinea |
    Sort-Object OffsetMin, ZonaHoraria, Equipo |
    Group-Object { "$($_.ZonaHoraria)|$($_.UTC)" }

foreach ($grupo in $zonas) {
    $primero = $grupo.Group[0]
    Write-Host ""
    Write-Host ("ZONA HORARIA: {0}" -f $primero.ZonaHoraria) -ForegroundColor Cyan
    Write-Host ("Desfase actual: {0}   |   Equipos: {1}" -f $primero.UTC, $grupo.Count) -ForegroundColor DarkCyan
    foreach ($fila in $grupo.Group) {
        Write-Fila -Valores @($fila.Equipo, $fila.Estado, $fila.Idioma, $fila.Formato, $fila.FechaHora) -Anchos $anchos -Color Green
    }
}

# 6. Equipos sin respuesta al final
if ($sinConexion.Count -gt 0) {
    Write-Host ""
    Write-Host "SIN CONEXION" -ForegroundColor Red
    Write-Host ("Equipos: {0}" -f $sinConexion.Count) -ForegroundColor DarkRed
    foreach ($fila in ($sinConexion | Sort-Object Equipo)) {
        Write-Fila -Valores @($fila.Equipo, $fila.Estado, $fila.Idioma, $fila.Formato, $fila.FechaHora) -Anchos $anchos -Color Red
    }
}

# 7. Resumen
Write-Host ""
Write-Host $lineaAncha -ForegroundColor Yellow
Write-Host ("  Total: {0}   |   En línea: {1}   |   Sin conexión: {2}   |   Zonas horarias: {3}" -f `
    $todos.Count, $enLinea.Count, $sinConexion.Count, @($zonas).Count) -ForegroundColor White
Write-Host $lineaAncha -ForegroundColor Yellow
Write-Host ""
