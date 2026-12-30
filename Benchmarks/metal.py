"""Read only the launched benchmark PID's signposts and Metal work from xctrace."""

import subprocess
import xml.etree.ElementTree as ET


def export(trace, schema, conditions=""):
    # Export schemas separately. Multiple tables in one export can omit schema metadata.
    path = trace.parent / (schema + ".xml")
    query = f'/trace-toc/run/data/table[@schema="{schema}"{conditions}]'
    subprocess.run(["xcrun", "xctrace", "export", "--input", trace, "--xpath", query,
                    "--output", path], check=True, timeout=180)
    return ET.parse(path).getroot()


def rows(document, pid):
    # Instruments interns elements, including process IDs nested inside other fields.
    ids = {node.get("id"): node for node in document.iter() if "id" in node.attrib}

    def resolve(node):
        return ids[node.get("ref")] if "ref" in node.attrib else node

    table, = document.findall("node")
    fields = [col.findtext("mnemonic") for col in table.findall("schema/col")]
    if "process" not in fields:
        raise ValueError("Missing process column in Instruments export")
    for row in table.findall("row"):
        if len(row) != len(fields):
            raise ValueError("Unexpected Instruments row width")
        values = dict(zip(fields, map(resolve, row)))
        process = values["process"].find("pid")
        if process is not None and resolve(process).text == str(pid):
            yield {field: elem.text for field, elem in values.items()}


def overlap_ns(start, end, intervals):
    # Clip at signposts and take the union so concurrent vertex and fragment
    # channels do not get counted twice.
    total, cursor = 0, start
    for a, b in sorted(intervals):
        left, right = max(cursor, a), min(b, end)
        if right > left:
            total += right - left
            cursor = right
    return total


def analyze(trace, pid, scenarios):
    signs = export(trace, "os-signpost",
                   ' and @category="PointsOfInterest" and not(@dynamic-tracing-enabled-subsystems)')
    markers = {}
    for row in rows(signs, pid):
        name = row["name"].removeprefix("Render ").lower()
        if row["subsystem"] == "com.acehinnnqru.pasket" and name in scenarios:
            markers.setdefault(name, []).append((row["event-type"], int(row["time"])))
    active = []
    for row in rows(export(trace, "metal-gpu-intervals"), pid):
        if row["state"] == "Active":
            start = int(row["start"])
            active.append((start, start + int(row["duration"])))
    result = {}
    for name in scenarios:
        marks = markers.get(name, [])
        if [x[0] for x in marks] != ["Begin", "End"] or marks[1][1] <= marks[0][1]:
            raise ValueError(f"Missing or ambiguous {name} signposts for PID {pid}")
        start, end = marks[0][1], marks[1][1]
        busy = overlap_ns(start, end, active)
        result[name] = dict(duration_ms=(end-start)/1e6, active_ms=busy/1e6 if busy else None,
                            active_percent=100*busy/(end-start) if busy else None)
    return result
