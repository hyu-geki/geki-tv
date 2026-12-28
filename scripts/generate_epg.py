#!/usr/bin/env python3
"""Gera o EPG (guia de programação) da GEKI TV em formato XMLTV.

Lê a grade editável em epg/grade.json (nomes, horários e descrições que o
hyu escolhe) e gera o arquivo epg.xml que os apps de IPTV leem. A grade se
repete todo dia; são gerados vários dias a partir de hoje (ontem incluído,
para o app sempre achar o programa atual).
"""

import argparse
import json
import os
import sys
import xml.etree.ElementTree as ET
from datetime import date, datetime, time, timedelta


def parse_hora(texto):
    """'06:30' -> time(6, 30); '24:00' -> None (significa meia-noite do dia seguinte)."""
    horas, minutos = texto.strip().split(":")
    horas, minutos = int(horas), int(minutos)
    if horas == 24 and minutos == 0:
        return None
    if not (0 <= horas <= 23 and 0 <= minutos <= 59):
        raise ValueError(f"horário inválido: {texto!r} (use HH:MM, ex.: 08:30)")
    return time(horas, minutos)


def fmt_xmltv(momento, fuso):
    return momento.strftime("%Y%m%d%H%M%S") + " " + fuso


def main():
    parser = argparse.ArgumentParser(description="Gera epg.xml (XMLTV) da GEKI TV")
    parser.add_argument("--config", default=os.environ.get("EPG_CONFIG", "/app/epg/grade.json"))
    parser.add_argument("--output", default=os.environ.get("EPG_OUTPUT", "/app/public/epg.xml"))
    parser.add_argument("--public-url", default=os.environ.get("PUBLIC_URL", ""),
                        help="domínio público, para o ícone da logo virar link completo")
    args = parser.parse_args()

    with open(args.config, encoding="utf-8") as f:
        grade = json.load(f)

    canal = grade.get("canal", {})
    canal_id = canal.get("id", "geki")
    canal_nome = canal.get("nome", "GEKI")
    fuso = grade.get("fuso", "-0300")
    dias = int(grade.get("dias_gerados", 7))
    programas = grade.get("programas", [])
    if not programas:
        sys.exit("epg/grade.json sem programas — adicione pelo menos um.")

    # Logo: caminho relativo vira link completo se PUBLIC_URL estiver definida
    logo = canal.get("logo", "/logo-geki.png")
    if logo.startswith("/") and args.public_url:
        logo = args.public_url.rstrip("/") + logo

    tv = ET.Element("tv", {"generator-info-name": "GEKI TV EPG"})

    canal_el = ET.SubElement(tv, "channel", {"id": canal_id})
    ET.SubElement(canal_el, "display-name", {"lang": "pt"}).text = canal_nome
    if logo:
        ET.SubElement(canal_el, "icon", {"src": logo})

    # Começa ontem para o app sempre encontrar o programa que está no ar
    primeiro_dia = date.today() - timedelta(days=1)
    total = 0
    for deslocamento in range(dias + 1):
        dia = primeiro_dia + timedelta(days=deslocamento)
        for prog in programas:
            inicio_hora = parse_hora(prog["inicio"])
            fim_hora = parse_hora(prog["fim"])
            inicio = datetime.combine(dia, inicio_hora or time(0, 0))
            if inicio_hora is None:  # inicio "24:00" = meia-noite seguinte
                inicio += timedelta(days=1)
            fim = datetime.combine(dia, fim_hora or time(0, 0))
            if fim_hora is None or fim <= inicio:  # vira a meia-noite
                fim += timedelta(days=1)

            prog_el = ET.SubElement(tv, "programme", {
                "start": fmt_xmltv(inicio, fuso),
                "stop": fmt_xmltv(fim, fuso),
                "channel": canal_id,
            })
            ET.SubElement(prog_el, "title", {"lang": "pt"}).text = prog["titulo"]
            if prog.get("descricao"):
                ET.SubElement(prog_el, "desc", {"lang": "pt"}).text = prog["descricao"]
            if prog.get("categoria"):
                ET.SubElement(prog_el, "category", {"lang": "pt"}).text = prog["categoria"]
            if logo:
                ET.SubElement(prog_el, "icon", {"src": logo})
            total += 1

    ET.indent(tv, space="  ")
    arvore = ET.ElementTree(tv)
    os.makedirs(os.path.dirname(os.path.abspath(args.output)), exist_ok=True)
    arvore.write(args.output, encoding="utf-8", xml_declaration=True)
    print(f"[geki] epg.xml gerado: {total} programas, {dias + 1} dias, canal {canal_id}")


if __name__ == "__main__":
    main()
