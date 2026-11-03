# Configuración Automática de Idioma, Región y Hora (update-datetime.ps1)

Este script de PowerShell automatiza la configuración completa del entorno regional de Windows. Se encarga de descargar e instalar paquetes de idioma (incluyendo componentes Core y Local Experience Packs), configurar los formatos de región, forzar la ubicación geográfica y establecer una tarea programada para mantener la hora del sistema sincronizada con los servidores de Google.

Todo el proceso se ejecuta de forma **silenciosa** (sin mostrar barras de progreso ni salidas en la consola) y está optimizado para despliegues desatendidos.

## 🚀 Características Principales

*   **Instalación Inteligente de Idiomas:** Detecta si el idioma solicitado está instalado. Si no lo está, descarga los paquetes básicos (Features on Demand) y el paquete de interfaz de usuario (LXP) necesarios desde Windows Update.
*   **Gestión de Dependencias (Core/LXP):** Resuelve automáticamente dependencias para variantes regionales (por ejemplo, instalando el núcleo `es-MX` requerido para soportar `es-CO`).
*   **Configuración Regional Precisa:** Ajusta el idioma de la interfaz (UI), formatos de fecha/moneda y fija la ubicación geográfica exacta (GeoID 57 - Colombia) para evitar asignaciones erróneas de Windows.
*   **Aplicación Global:** Copia la nueva configuración de idioma y región a la Pantalla de Inicio (Welcome Screen) y a las cuentas de nuevos usuarios.
*   **Sincronización de Hora Resiliente:** Crea una tarea programada (`SincronizarHoraGoogle`) que se ejecuta con privilegios de `SYSTEM` al iniciar sesión. Sincroniza la hora del sistema leyendo las cabeceras HTTP de Google, lo que funciona incluso si los puertos NTP tradicionales (123) están bloqueados en la red.
*   **Reinicio Inteligente:** Reinicia el equipo automáticamente **solo** si se descargó e instaló un nuevo paquete de idioma. Si el idioma ya estaba instalado, omite el reinicio.

## 📋 Requisitos Previos

*   Sistema Operativo: **Windows 10 o Windows 11**.
*   Privilegios: El script **debe ejecutarse como Administrador**.
*   Conectividad: Se requiere conexión a Internet para descargar paquetes de idioma (Windows Update) y para la sincronización de la hora (acceso HTTP a `google.com`).

## ⚙️ Parámetros

El script acepta los siguientes parámetros opcionales. Si se omiten, utilizará los valores por defecto.

| Parámetro | Tipo | Valores Permitidos | Valor por Defecto | Descripción |
| :--- | :--- | :--- | :--- | :--- |
| `-Zona` | String | `'Pacific'`, `'Bogota'` | `'Bogota'` | Define la zona horaria del sistema. |
| `-IdiomaUI` | String | Cualquier código de idioma (ej. `'es-CO'`, `'en-US'`) | `'es-CO'` | Define el idioma de la interfaz de usuario y menús. |
| `-IdiomaRegion` | String | Cualquier código de idioma | `'es-CO'` | Define los formatos de fecha, hora y moneda. |

## 💻 Ejemplos de Uso

Abre una consola de PowerShell como Administrador y ejecuta los siguientes comandos según tus necesidades:

### 1. Ejecución con valores por defecto (Español Colombia, Zona Bogotá)
```powershell
powershell.exe -ExecutionPolicy Bypass -WindowStyle Hidden -File ".\update-datetime.ps1"
```

### 2. Ejecución personalizada (Interfaz en Inglés, Región en Español Colombia)
```powershell
powershell.exe -ExecutionPolicy Bypass -WindowStyle Hidden -File ".\update-datetime.ps1" -Zona 'Bogota' -IdiomaUI 'en-US' -IdiomaRegion 'es-CO'
```

### 3. Ejecución para otra zona horaria (Zona Pacífico, Interfaz y Región Inglés)
```powershell
powershell.exe -ExecutionPolicy Bypass -WindowStyle Hidden -File ".\update-datetime.ps1" -Zona 'Pacific' -IdiomaUI 'en-US' -IdiomaRegion 'en-US'
```

## 🛠️ Detalles Técnicos de la Tarea Programada

*   **Nombre:** `SincronizarHoraGoogle`
*   **Usuario:** `NT AUTHORITY\SYSTEM` (Máximos privilegios, sin ventana interactiva).
*   **Desencadenador:** Al iniciar sesión (`AtLogOn`), con un retraso de 20 segundos para asegurar que haya conectividad a red.
*   **Lógica de Reintentos:** Intenta conectarse a Google hasta 5 veces (con pausas de 5 segundos) en caso de que la red tarde en inicializarse.

## ⚠️ Notas Importantes

*   **Política de Ejecución:** Es altamente recomendable usar `-ExecutionPolicy Bypass` al llamar al script para evitar bloqueos de seguridad locales de PowerShell.
*   **Visibilidad:** El parámetro `-WindowStyle Hidden` en la línea de comandos evita que la ventana negra de PowerShell parpadee o se mantenga visible mientras el script corre de fondo.
*   **Cambios de Interfaz:** Si ejecutas el script para cambiar entre idiomas que *ya estaban instalados*, el equipo no se reiniciará automáticamente. Deberás cerrar sesión o reiniciar manualmente para que Windows aplique la nueva interfaz gráfica en el Explorador y Configuración.