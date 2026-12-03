# Estado.ps1 - Paso 11 (v1.7): estado compartido (fase, porcentaje, log, muestras, resultados y cancelar).
# Un solo objeto que consola y panel leen y escriben; es la base del panel web local (Paso 12).
# Por ahora NO esta conectado a Principal.ps1 ni a Watch-Fase: se conecta en el Paso 12.
# Seguro entre hilos (lock sobre SyncRoot). Compatible con Windows PowerShell 5.0 o superior. Guardar como UTF-8 con BOM.

function New-EstadoCompartido {
    param([int]$MaxLog = 500, [int]$MaxMuestras = 20000)
    return [hashtable]::Synchronized(@{
        Estado = 'inactivo'            # inactivo | corriendo | terminado | cancelado | error
        Etapa = ''
        Fase = ''
        Porcentaje = 0
        Mensaje = ''
        Inicio = $null
        Fin = $null
        Cancelar = $false
        Log = (New-Object System.Collections.ArrayList)
        LogSeq = 0
        Muestras = (New-Object System.Collections.ArrayList)
        Resultados = (New-Object System.Collections.ArrayList)
        MaxLog = $MaxLog
        MaxMuestras = $MaxMuestras
    })
}

function Lock-Estado {
    param($E, [scriptblock]$Accion)
    [System.Threading.Monitor]::Enter($E.SyncRoot)
    try { & $Accion } finally { [System.Threading.Monitor]::Exit($E.SyncRoot) }
}

function Set-EstadoFase {
    # Solo cambia lo que se pasa (un parametro de texto vacio por defecto NO es $null, por eso se usa PSBoundParameters).
    param($E, [string]$Etapa, [string]$Fase, $Porcentaje, [string]$Mensaje, [string]$Estado)
    $dado = $PSBoundParameters
    Lock-Estado $E {
        if ($dado.ContainsKey('Etapa')) { $E.Etapa = $Etapa }
        if ($dado.ContainsKey('Fase')) { $E.Fase = $Fase }
        if ($dado.ContainsKey('Porcentaje')) { $E.Porcentaje = [int][math]::Max(0, [math]::Min(100, [double]$Porcentaje)) }
        if ($dado.ContainsKey('Mensaje')) { $E.Mensaje = $Mensaje }
        if ($dado.ContainsKey('Estado') -and $Estado) {
            $E.Estado = $Estado
            if ($Estado -eq 'corriendo' -and -not $E.Inicio) { $E.Inicio = Get-Date }
            if ($Estado -in 'terminado', 'cancelado', 'error') { $E.Fin = Get-Date }
        }
    }
}

function Add-EstadoLog {
    param($E, [string]$Texto, [string]$Nivel = 'INFO')
    Lock-Estado $E {
        $E.LogSeq = [int]$E.LogSeq + 1
        [void]$E.Log.Add((New-Object psobject -Property @{ Id = $E.LogSeq; Hora = (Get-Date -Format 'HH:mm:ss'); Nivel = $Nivel; Texto = $Texto }))
        $extra = $E.Log.Count - [int]$E.MaxLog
        if ($extra -gt 0) { $E.Log.RemoveRange(0, $extra) }
    }
}

function Add-EstadoMuestra {
    # Una muestra de sensores (hashtable u objeto). Si se pasa el tope se descarta el 10% mas viejo.
    param($E, $Muestra)
    Lock-Estado $E {
        [void]$E.Muestras.Add($Muestra)
        if ($E.Muestras.Count -gt [int]$E.MaxMuestras) { $E.Muestras.RemoveRange(0, [int]([int]$E.MaxMuestras / 10)) }
    }
}

function Add-EstadoResultado {
    param($E, $Check)
    Lock-Estado $E { [void]$E.Resultados.Add($Check) }
}

function Request-EstadoCancelar {
    param($E)
    Lock-Estado $E { $E.Cancelar = $true }
}

function Test-EstadoCancelado {
    param($E)
    if ($null -eq $E) { return $false }
    return [bool]$E.Cancelar
}

function Get-EstadoInstantanea {
    # Copia plana para mostrar o convertir a JSON. -DesdeLog devuelve solo las lineas de log con Id mayor (consulta incremental).
    param($E, [int]$DesdeLog = 0, [switch]$ConResultados)
    # Lock-Estado devuelve lo que produce el bloque (una asignacion adentro quedaria en un ambito hijo)
    $r = Lock-Estado $E {
        $seg = 0
        if ($E.Inicio) {
            $fin = Get-Date
            if ($E.Fin) { $fin = $E.Fin }
            $seg = [int](($fin - $E.Inicio).TotalSeconds)
        }
        $nuevo = @($E.Log | Where-Object { $_.Id -gt $DesdeLog })
        $ult = $null
        if ($E.Muestras.Count -gt 0) { $ult = $E.Muestras[$E.Muestras.Count - 1] }
        $res = @()
        if ($ConResultados) { $res = @($E.Resultados) }
        New-Object psobject -Property @{
            Estado = $E.Estado; Etapa = $E.Etapa; Fase = $E.Fase; Porcentaje = $E.Porcentaje; Mensaje = $E.Mensaje
            Cancelar = [bool]$E.Cancelar; Segundos = $seg
            LogNuevo = $nuevo; UltimoLog = [int]$E.LogSeq
            UltimaMuestra = $ult; CantMuestras = $E.Muestras.Count; CantResultados = $E.Resultados.Count
            Resultados = $res
        }
    }
    return $r
}
