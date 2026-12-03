"""Check incident links and render PromQL cases from the provisioned dashboards."""

import json
import re
import sys
import unittest
from pathlib import Path
from urllib.parse import parse_qs, quote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
DASHBOARDS = {
    name: json.loads((ROOT / "dashboards" / f"{name}.json").read_text())
    for name in ("stack-health", "service-health", "logs")
}


def panel(dashboard, title):
    return next(p for p in DASHBOARDS[dashboard]["panels"] if p["title"] == title)


class IncidentContracts(unittest.TestCase):
    def test_navigation_preserves_time_and_selection(self):
        for name in ("service-health", "logs"):
            destination = "logs" if name == "service-health" else "service-health"
            link = next(
                link
                for link in DASHBOARDS[name]["links"]
                if f"/d/{destination}/" in link.get("url", "")
            )
            self.assertTrue(link["keepTime"])
            self.assertTrue(link["includeVars"])
        links = panel("stack-health", "Ingest by Project")["fieldConfig"]["defaults"][
            "links"
        ]
        for destination in ("service-health", "logs"):
            self.assertTrue(
                any(f"/d/{destination}/" in link.get("url", "") for link in links),
                f"missing Ingest by Project link to {destination}",
            )
        for link in links:
            self.assertIn("${__field.labels.project:percentencode}", link["url"])
            self.assertIn("${__field.labels.env:percentencode}", link["url"])
            self.assertIn("${__url_time_range}", link["url"])

    def test_trace_search_preserves_incident_context(self):
        urls = {
            name: next(
                x["url"]
                for x in DASHBOARDS[name]["links"]
                if x["title"] == "Search project traces"
            )
            for name in ("service-health", "logs")
        }
        # Links can't be shared between dashboards, so the two copies must not drift.
        self.assertEqual(urls["service-health"], urls["logs"])
        for url in urls.values():
            for variable, value in (
                ("${project:percentencode}", quote("cml gallery&x", safe="")),
                ("${env:percentencode}", "prod"),
                ("${__from}", "1764792000000"),
                ("${__to}", "1764795600000"),
                ("${__org.id}", "1"),
            ):
                url = url.replace(variable, value)
            path = urlsplit(url)
            params = parse_qs(path.query)
            trace = json.loads(params["panes"][0])["trace"]
            self.assertEqual(path.path, "/explore")
            self.assertEqual(params["orgId"], ["1"])
            self.assertEqual(
                trace["range"], {"from": "1764792000000", "to": "1764795600000"}
            )
            self.assertEqual(trace["datasource"], "tempo")
            self.assertEqual(trace["queries"][0]["queryType"], "traceql")
            self.assertEqual(trace["queries"][0]["datasource"]["uid"], "tempo")
            self.assertEqual(
                trace["queries"][0]["query"],
                '{ resource.project = "cml gallery&x" && resource.env = "prod" }',
            )

    def test_service_health_includes_probe_only_projects(self):
        variables = DASHBOARDS["service-health"]["templating"]["list"]
        for name in ("project", "env"):
            variable = next(v for v in variables if v["name"] == name)
            self.assertIn('up{job="blackbox"', variable["query"]["query"])
            self.assertEqual(variable["query"]["qryType"], 3)
            self.assertEqual(variable["refresh"], 2)
            # query_result returns whole series lines; the regex must pick the label value.
            line = '{%s="cml-gallery"} 1 1764792000000' % name
            self.assertEqual(
                re.search(variable["regex"].strip("/"), line).group(1), "cml-gallery"
            )
        probes = panel("service-health", "Outside-in Probes")
        for target in probes["targets"]:
            self.assertTrue(target["instant"])
        self.assertIn(
            "Last sample age",
            probes["transformations"][-1]["options"]["renameByName"].values(),
        )

    def test_unknown_values_and_staleness_remain_visible(self):
        for p in DASHBOARDS["service-health"]["panels"]:
            if p["type"] == "stat":
                self.assertEqual(p["fieldConfig"]["defaults"]["noValue"], "Unknown")
        self.assertIn(
            "timestamp(",
            panel("service-health", "Newest Metric Age")["targets"][0]["expr"],
        )
        self.assertTrue(
            panel("stack-health", "Active Alerts")["options"]["stateFilter"]["noData"]
        )

    def test_runbook_and_signal_styles(self):
        for dashboard in DASHBOARDS.values():
            self.assertTrue(
                any(
                    "RUNBOOK.md#incident-workflow" in x.get("url", "")
                    for x in dashboard["links"]
                )
            )
        export = panel("stack-health", "Collector Export Failures")
        self.assertIn("(solid)", export["targets"][0]["legendFormat"])
        self.assertIn("(dashed)", export["targets"][1]["legendFormat"])
        self.assertIn("(dotted)", export["targets"][2]["legendFormat"])


def render_promtool_cases():
    template = (ROOT / "tests" / "dashboard-rules.test.yml").read_text()
    queries = {}
    for token, title, target in (
        ("ERROR_RATE", "Error Rate", 0),
        ("ERROR_TIMESERIES", "Error Rate over Time", 0),
        ("METRIC_AGE", "Newest Metric Age", 0),
        ("PROBE_STATUS", "Outside-in Probes", 0),
        ("PROBE_AGE", "Outside-in Probes", 1),
    ):
        queries[token] = panel("service-health", title)["targets"][target]["expr"]
    for variable in DASHBOARDS["service-health"]["templating"]["list"]:
        if variable["name"] in ("project", "env"):
            query = variable["query"]["query"]
            queries[f"{variable['name'].upper()}_OPTIONS"] = query.removeprefix(
                "query_result("
            ).removesuffix(")")
    for token, expr in queries.items():
        for variable, value in (
            ("${service:regex}", "api"),
            ("$project", "review"),
            ("$env", "test"),
            ("${project:regex}", "review"),
            ("${env:regex}", "test"),
            ("$service", "api"),
            ("$__rate_interval", "2m"),
            ("${__range_s}", "600"),
        ):
            expr = expr.replace(variable, value)
        template = template.replace(f"expr: {token}", f"expr: {json.dumps(expr)}")
    return template


if __name__ == "__main__":
    result = unittest.main(exit=False).result
    if not result.wasSuccessful():
        sys.exit(1)
    sys.stdout.write(render_promtool_cases())
