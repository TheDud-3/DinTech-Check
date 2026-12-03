# Cómo actualizar este repositorio (sin saber Git)

Tenés tres caminos, de más fácil a más completo.

## A. Desde la web de GitHub (el más fácil)

1. Entrá al repositorio en github.com.
2. **Add file > Upload files**.
3. Arrastrá los archivos o carpetas nuevos y escribí un mensaje corto en «Commit changes» (por ejemplo: «Subo el kit completo»).
4. **Commit changes**. Listo.

Ojo: no subas `tools\`, `descargas\` ni `Reportes\` (tienen herramientas de terceros y datos de clientes). El `.gitignore` los frena si usás Git, pero la web los sube si los arrastrás.

## B. GitHub Desktop (recomendado para uso diario)

1. Instalá [GitHub Desktop](https://desktop.github.com/) e iniciá sesión.
2. **File > Clone repository** y elegí DinTech-Check.
3. Copiá tu kit sobre esa carpeta (o trabajá directamente en ella).
4. En GitHub Desktop aparecen los archivos cambiados. Escribí un resumen y tocá **Commit to main**, después **Push origin**.

## C. Línea de comandos

```
git clone https://github.com/TheDud-3/DinTech-Check.git
cd DinTech-Check
git add .
git commit -m "Describe el cambio"
git push
```

## Primera subida: qué archivos van

Subí del kit: `Iniciar.bat`, `Preparar-Herramientas.bat/.ps1`, `Principal.ps1`, `Preflight.ps1`, `config.json`, `LEEME.txt`, `NOTICE.txt`, `Resumen-Cliente.bat/.ps1`, `Verificar-Kit.bat`, y las carpetas `lib`, `web`, `tests` y `.github`. **No** subas `tools`, `descargas` ni `Reportes`.

Si subís por la web, los archivos se guardan tal cual (con su BOM y sus saltos CRLF), que es lo que el kit necesita.

## Antes de subir

Corré `Verificar-Kit.bat`: si dice «Todo bien», los archivos cumplen las reglas del kit (BOM, CRLF, PowerShell 5). GitHub Actions lo vuelve a correr solo y muestra una tilde verde o una cruz roja.

## Si algo salió mal

- **Subí algo que no debía** (datos de un cliente, por ejemplo): avisá antes de seguir; borrar el archivo no alcanza porque queda en el historial.
- **Cruz roja en Actions**: abrí el detalle; cada hallazgo dice archivo, línea y regla incumplida.
