#!/usr/bin/env python3
"""
Script interactivo para listar recursos de Terraform y marcarlos como tainted.
Se usa con `make taint` (sin parámetros) para seleccionar recursos.
"""

import subprocess
import sys
import os
import re
import tty
import termios


def discover_bare_resources(terraform_dir: str) -> list[str]:
    """Escanea los archivos .tf y extrae todos los recursos (tipo.nombre)."""
    resources = []
    pattern = re.compile(r'^resource\s+"([^"]+)"\s+"([^"]+)"', re.MULTILINE)

    for root, _dirs, files in os.walk(terraform_dir):
        for fname in sorted(files):
            if fname.endswith('.tf'):
                filepath = os.path.join(root, fname)
                try:
                    with open(filepath, 'r') as f:
                        content = f.read()
                    for match in pattern.finditer(content):
                        res_type = match.group(1)
                        res_name = match.group(2)
                        resources.append(f"{res_type}.{res_name}")
                except Exception:
                    pass

    return sorted(set(resources))


def list_state_addresses(terraform_dir: str) -> list[str] | None:
    """Devuelve las direcciones de todos los recursos del estado (lectura).

    Devuelve None si no se puede obtener el estado (p. ej. plugin sin instalar).
    """
    try:
        result = subprocess.run(
            ['terraform', f'-chdir={terraform_dir}', 'state', 'list'],
            capture_output=True, text=True
        )
        if result.returncode != 0:
            return None
        return result.stdout.split()
    except Exception:
        return None


def instance_sort_key(address: str):
    """Orden estable: índices numéricos primero, en orden ascendente."""
    match = re.match(r'^(.*?)\[(.*?)\]$', address)
    if match:
        base, idx = match.groups()
        idx = idx.strip('"\'')
        if idx.isdigit():
            return (base, 0, int(idx), '')
        return (base, 1, 0, idx)
    return (address, 0, 0, '')


def expand_instances(bare_resource: str, state_addresses: list[str] | None) -> list[str]:
    """Expande una dirección desnuda a sus direcciones por instancia.

    Recursos con count/for_each -> ['res.name[0]', 'res.name[1]', ...]
    Recursos singleton -> ['res.name']
    Si el estado no está disponible, devuelve la dirección desnuda.
    """
    if state_addresses is None:
        return [bare_resource]

    prefix = bare_resource + '['
    instances = [
        addr for addr in state_addresses
        if addr == bare_resource or addr.startswith(prefix)
    ]

    if not instances:
        return [bare_resource]

    instances.sort(key=instance_sort_key)
    return instances


def interactive_select(resources, labels):
    """Interfaz interactiva para seleccionar recursos."""
    selected = set()
    cursor = 0

    fd = sys.stdin.fileno()
    old_attrs = termios.tcgetattr(fd)  # Una sola llamada

    try:
        # Configurar terminal para modo raw (una vez)
        attrs = old_attrs  # Reutilizamos old_attrs
        attrs[3] = attrs[3] & ~termios.ECHO & ~termios.ICANON
        attrs[6][termios.VMIN] = 0
        attrs[6][termios.VTIME] = 1
        termios.tcsetattr(fd, termios.TCSADRAIN, attrs)

        while True:
            os.system('clear' if os.name != 'nt' else 'cls')
            print("=" * 65)
            print("  Selecciona recursos para marcar como TAINTED")
            print("=" * 65)
            print()

            start = max(0, cursor - 6)
            end = min(len(resources), start + 15)

            for i in range(start, end):
                res = resources[i]
                marker = "✔" if res in selected else " "
                highlight = ">>>" if i == cursor else "   "
                print(f"  {highlight}[{marker}] {labels[res]}")

            print()
            print("  [↑/↓] Navegar  [ESPACIO] Seleccionar  [ENTER] Aceptar  [ESC] Cancelar")
            print(f"  Seleccionados: {len(selected)}/{len(resources)}")
            print("=" * 65)

            # Leer una tecla
            key = sys.stdin.read(1)

            if key == '\x1b':  # Escape - leer siguiente byte
                key2 = sys.stdin.read(1)
                if key2 == '[':
                    key3 = sys.stdin.read(1)
                    if key3 == 'A':  # Up arrow
                        cursor = max(0, cursor - 1)
                        continue
                    elif key3 == 'B':  # Down arrow
                        cursor = min(len(resources) - 1, cursor + 1)
                        continue
                # Si no es una flecha, es Escape puro
                print("\n  Cancelado.")
                sys.exit(0)
            elif key == '\n':
                break
            elif key == ' ':  # Space
                if 0 <= cursor < len(resources):
                    res = resources[cursor]
                    if res in selected:
                        selected.discard(res)
                    else:
                        selected.add(res)

    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old_attrs)

    return list(selected)


def main():
    terraform_dir = os.environ.get('TF_DIR', 'terraform')
    if not os.path.isabs(terraform_dir):
        terraform_dir = os.path.join(os.getcwd(), terraform_dir)

    if not os.path.isdir(terraform_dir):
        print(f"Error: Directorio de Terraform no encontrado: {terraform_dir}")
        sys.exit(1)

    bare_resources = discover_bare_resources(terraform_dir)

    if not bare_resources:
        print("No se encontraron recursos de Terraform.")
        sys.exit(1)

    state_addresses = list_state_addresses(terraform_dir)
    if state_addresses is None:
        print("Aviso: no se pudo obtener el estado de Terraform; "
              "los recursos se taintearán como dirección desnuda.")

    # Expandir cada recurso (con sus instancias) una sola vez
    taint_targets = {
        resource: expand_instances(resource, state_addresses)
        for resource in bare_resources
    }

    # Etiquetas para la pantalla: contar instancias cuando sea > 1
    labels = {}
    for resource, addresses in taint_targets.items():
        labels[resource] = f"{resource} ({len(addresses)} instancias)" if len(addresses) > 1 else resource

    total_instances = sum(len(v) for v in taint_targets.values())
    print(f"Se encontraron {len(bare_resources)} recursos de Terraform "
          f"({total_instances} instancia(s) en el estado).\n")

    selected = interactive_select(bare_resources, labels)

    if not selected:
        print("\nNingún recurso seleccionado. Cancelado.")
        sys.exit(0)

    n_instances = sum(len(taint_targets[r]) for r in selected)
    print(f"\nMarcando {n_instances} instancia(s) de {len(selected)} recurso(s) como tainted...")

    ok = 0
    failed = 0

    for resource in selected:
        for address in taint_targets[resource]:
            print(f"  → {address}...", end=' ', flush=True)
            result = subprocess.run(
                ['terraform', f'-chdir={terraform_dir}', 'taint', address],
                capture_output=True, text=True
            )
            if result.returncode == 0:
                print("OK")
                ok += 1
            else:
                print("ERROR")
                print(result.stderr.strip())
                failed += 1

    print(f"\nListo: {ok} tainted, {failed} fallido(s).")


if __name__ == '__main__':
    main()
