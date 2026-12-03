# KitChecks.ps1 - chequeos de las reglas de diseno del kit (BOM, CRLF, ASCII, sintaxis de PowerShell 5, CIM, variables).
# Compatible con Windows PowerShell 5.0 o superior. Guardar como UTF-8 con BOM.
# Cada chequeo devuelve objetos { Archivo; Regla; Detalle }. Lista vacia = todo bien.

function Get-ArchivosKit {
    param([string]$Raiz)
    Get-ChildItem -LiteralPath $Raiz -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '[\\/](tools|descargas|Reportes|\.git|node_modules)[\\/]' }
}

function New-Hallazgo {
    param([string]$Archivo, [string]$Regla, [string]$Detalle)
    return (New-Object psobject -Property @{ Archivo = $Archivo; Regla = $Regla; Detalle = $Detalle })
}

function Test-FormatoArchivo {
    # .ps1: UTF-8 con BOM y CRLF. .bat: solo ASCII y CRLF. LEEME.txt: ASCII.
    param([string]$Raiz)
    $out = @()
    foreach ($f in @(Get-ArchivosKit $Raiz)) {
        $ext = $f.Extension.ToLowerInvariant()
        $esLeeme = ($f.Name -ieq 'LEEME.txt')
        if ($ext -ne '.ps1' -and $ext -ne '.bat' -and -not $esLeeme) { continue }
        $b = [System.IO.File]::ReadAllBytes($f.FullName)
        $rel = $f.FullName.Substring($Raiz.Length).TrimStart('\', '/')
        if ($ext -eq '.ps1') {
            if (-not ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)) { $out += New-Hallazgo $rel 'BOM' 'El .ps1 debe guardarse en UTF-8 con BOM.' }
        } else {
            $no = 0
            foreach ($x in $b) { if ($x -gt 127) { $no++ } }
            if ($no -gt 0) { $out += New-Hallazgo $rel 'ASCII' ('Solo ASCII: tiene {0} byte(s) fuera de rango (acentos o simbolos).' -f $no) }
        }
        if ($ext -eq '.ps1' -or $ext -eq '.bat') {
            $lf = 0
            for ($i = 0; $i -lt $b.Length; $i++) { if ($b[$i] -eq 10 -and ($i -eq 0 -or $b[$i - 1] -ne 13)) { $lf++ } }
            if ($lf -gt 0) { $out += New-Hallazgo $rel 'CRLF' ('Debe usar saltos CRLF: hay {0} salto(s) LF sueltos.' -f $lf) }
        }
    }
    return $out
}

function Test-SintaxisPowerShell {
    # Parseo + construcciones que no existen en Windows PowerShell 5 (ternario, && y ||, ?., ??, -Parallel, etc.) + WMIC.
    param([string]$Raiz)
    $out = @()
    $paramsNuevos = @('Parallel', 'ThrottleLimit', 'AsHashtable', 'AsByteStream', 'NoEmphasis')
    $cmdsNuevos = @('Join-String', 'Get-Error', 'Test-Json', 'ConvertFrom-Markdown')
    foreach ($f in @(Get-ArchivosKit $Raiz | Where-Object { $_.Extension -ieq '.ps1' })) {
        $rel = $f.FullName.Substring($Raiz.Length).TrimStart('\', '/')
        $tokens = $null; $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errs)
        foreach ($e in @($errs)) { $out += New-Hallazgo $rel 'PARSEO' ('Linea {0}: {1}' -f $e.Extent.StartLineNumber, $e.Message) }
        if (-not $ast) { continue }
        foreach ($n in @($ast.FindAll({ $true }, $true))) {
            $t = $n.GetType().Name
            $lin = $n.Extent.StartLineNumber
            if ($t -eq 'TernaryExpressionAst') { $out += New-Hallazgo $rel 'PS7' ('Linea {0}: operador ternario (?:), solo existe en PowerShell 7.' -f $lin) }
            elseif ($t -eq 'PipelineChainAst') { $out += New-Hallazgo $rel 'PS7' ('Linea {0}: && o ||, solo existen en PowerShell 7.' -f $lin) }
            elseif ($t -eq 'MemberExpressionAst' -and $n.PSObject.Properties['NullConditional'] -and $n.NullConditional) { $out += New-Hallazgo $rel 'PS7' ('Linea {0}: acceso con ?. , solo existe en PowerShell 7.' -f $lin) }
            elseif ($t -eq 'AssignmentStatementAst' -and $n.Operator.ToString() -match 'QuestionQuestion') { $out += New-Hallazgo $rel 'PS7' ('Linea {0}: operador ??= , solo existe en PowerShell 7.' -f $lin) }
            elseif ($t -eq 'BinaryExpressionAst' -and $n.Operator.ToString() -match 'QuestionQuestion') { $out += New-Hallazgo $rel 'PS7' ('Linea {0}: operador ?? , solo existe en PowerShell 7.' -f $lin) }
            elseif ($t -eq 'CommandParameterAst' -and ($paramsNuevos -contains $n.ParameterName)) { $out += New-Hallazgo $rel 'PS7' ('Linea {0}: parametro -{1}, no existe en Windows PowerShell 5.' -f $lin, $n.ParameterName) }
            elseif ($t -eq 'CommandAst') {
                $nom = [string]$n.GetCommandName()
                if ($nom -match '^(wmic|wmic\.exe|Get-WmiObject|gwmi|Invoke-WmiMethod)$') { $out += New-Hallazgo $rel 'CIM' ('Linea {0}: usar CIM (Get-CimInstance), no {1}.' -f $lin, $nom) }
                elseif ($cmdsNuevos -contains $nom) { $out += New-Hallazgo $rel 'PS7' ('Linea {0}: {1} no existe en Windows PowerShell 5.' -f $lin, $nom) }
            }
        }
    }
    return $out
}

function Test-VariablesPorMayuscula {
    # En PowerShell $s y $S son la misma variable: dentro de una funcion no deben convivir nombres cortos que solo difieren en mayusculas.
    param([string]$Raiz, [int]$LargoMax = 2)
    $out = @()
    foreach ($f in @(Get-ArchivosKit $Raiz | Where-Object { $_.Extension -ieq '.ps1' })) {
        $rel = $f.FullName.Substring($Raiz.Length).TrimStart('\', '/')
        $tokens = $null; $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errs)
        if (-not $ast) { continue }
        $ambitos = @($ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
        foreach ($fn in $ambitos) {
            $nombres = New-Object System.Collections.Hashtable ([System.StringComparer]::Ordinal)
            foreach ($v in @($fn.FindAll({ param($x) $x -is [System.Management.Automation.Language.VariableExpressionAst] }, $true))) {
                $nm = [string]$v.VariablePath.UserPath
                if ($nm.Length -le $LargoMax -and $nm -match '^[A-Za-z]+$') {
                    $k = $nm.ToLowerInvariant()
                    if (-not $nombres.ContainsKey($k)) { $nombres[$k] = New-Object System.Collections.Hashtable ([System.StringComparer]::Ordinal) }
                    $nombres[$k][$nm] = $true
                }
            }
            foreach ($k in $nombres.Keys) {
                if ($nombres[$k].Count -gt 1) { $out += New-Hallazgo $rel 'VARIABLES' ('Funcion {0}: {1} conviven y en PowerShell son la misma variable.' -f $fn.Name, ((@($nombres[$k].Keys) | ForEach-Object { '$' + $_ }) -join ' y ')) }
            }
        }
    }
    return $out
}
