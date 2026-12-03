#!/usr/bin/env python3
"""Prepara esta copia para instalar Dot en tus propios iPhone y Apple Watch.

Uso:
    python3 tools/configurar_firma.py --equipo ABCDE12345 --prefijo com.tunombre.dot

--equipo   Tu Team ID de Apple: 10 letras o números. En Xcode está en
           Ajustes > Cuentas > tu Apple ID; también sirve el equipo personal
           gratuito.
--prefijo  Un prefijo único y tuyo para los identificadores de las apps, por
           ejemplo com.tunombre.dot. Sustituye a dev.dotwatch.app en la
           configuración, los permisos y los pocos sitios del código que
           deben coincidir con ellos.

No se conecta a nada ni toca tu cuenta: solo cambia archivos de esta carpeta
y crea Configuration/Local.xcconfig, que Git ignora. Para volver a cambiar el
prefijo, pasa también --anterior con el que pusiste la primera vez.
"""
import argparse
import pathlib
import re
import sys

RAIZ = pathlib.Path(__file__).resolve().parent.parent
ORIGINAL = "dev.dotwatch.app"
EXTENSIONES = {".swift", ".plist", ".entitlements", ".js", ".json", ".yml", ".pbxproj"}
CARPETAS = ["Apps", "Configuration"]
SUELTOS = ["project.yml", "DotWatch.xcodeproj/project.pbxproj"]


def archivos_con(prefijo):
    candidatos = [RAIZ / ruta for ruta in SUELTOS]
    for carpeta in CARPETAS:
        for ruta in (RAIZ / carpeta).rglob("*"):
            if ruta.is_file() and ruta.suffix in EXTENSIONES and "Notices" not in ruta.parts:
                candidatos.append(ruta)
    return [ruta for ruta in candidatos if ruta.is_file() and prefijo in ruta.read_text(encoding="utf-8")]


def main():
    lector = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    lector.add_argument("--equipo", required=True, help="Team ID de Apple (10 caracteres)")
    lector.add_argument("--prefijo", required=True, help="Prefijo único, por ejemplo com.tunombre.dot")
    lector.add_argument("--anterior", default=ORIGINAL, help=f"Prefijo que hay ahora (por defecto {ORIGINAL})")
    datos = lector.parse_args()

    if not re.fullmatch(r"[A-Z0-9]{10}", datos.equipo):
        sys.exit("El equipo debe tener 10 letras mayúsculas o números, por ejemplo ABCDE12345.")
    if not re.fullmatch(r"[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+", datos.prefijo):
        sys.exit("El prefijo debe parecerse a com.tunombre.dot: palabras separadas por puntos, sin espacios.")

    if datos.prefijo != datos.anterior:
        archivos = archivos_con(datos.anterior)
        if not archivos:
            sys.exit(f"No encuentro {datos.anterior} en la configuración. Si ya pusiste otro prefijo, indícalo con --anterior.")
        for ruta in archivos:
            texto = ruta.read_text(encoding="utf-8")
            ruta.write_text(texto.replace(datos.anterior, datos.prefijo), encoding="utf-8")
            print(f"Prefijo cambiado en {ruta.relative_to(RAIZ)}")

    local = RAIZ / "Configuration" / "Local.xcconfig"
    local.write_text(
        "// Creado por tools/configurar_firma.py. Git lo ignora: no lo subas.\n"
        f"DEVELOPMENT_TEAM = {datos.equipo}\n"
        "CODE_SIGN_STYLE = Automatic\n",
        encoding="utf-8",
    )
    print(f"Equipo guardado en {local.relative_to(RAIZ)}")
    print("Listo. Abre DotWatch.xcodeproj en Xcode y ejecuta el esquema DotPrivate en tu iPhone.")


if __name__ == "__main__":
    main()
