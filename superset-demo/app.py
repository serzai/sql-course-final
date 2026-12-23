import json
import os
from pathlib import Path

from flask import Response, abort, redirect, render_template_string, request, url_for
from flask_login import current_user
from sqlalchemy import inspect
from sqlalchemy.engine import URL
from superset.app import create_app
from superset.extensions import db, security_manager

root = Path(__file__).parent
app = create_app()
allowed_hosts = {"127.0.0.1:8088", "localhost:8088"}
origin = "http://127.0.0.1:8088"
if os.getenv("CODESPACE_NAME"):
    domain = os.getenv("GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN", "app.github.dev")
    host = f"{os.environ['CODESPACE_NAME']}-8088.{domain}"
    allowed_hosts.add(host)
    origin = f"https://{host}"
pages = {
    "overview": "/superset/dashboard/purchase-analysis/?standalone=2&expand_filters=1",
    "datasets": "/tablemodelview/list/",
    "charts": "/chart/list/",
    "dashboards": "/dashboard/list/",
    "sql": "/sqllab/",
}


def setup_workspace():
    from superset.connectors.sqla.models import SqlaTable
    from superset.models.core import Database

    if not security_manager.find_user(username="admin"):
        user = security_manager.add_user(
            "admin", "Local", "Admin", "admin@localhost",
            security_manager.find_role("Admin"), "admin",
        )
        if not user:
            raise RuntimeError("Не удалось создать пользователя Superset")

    database = db.session.query(Database).filter_by(database_name="Учебные операции").one()
    schema = "receipt_analysis"
    registered = db.session.query(SqlaTable).filter_by(database_id=database.id, schema=schema)
    with database.get_sqla_engine() as engine:
        names = inspect(engine).get_table_names(schema=schema)
    for name in sorted(set(names) - {table.table_name for table in registered}):
        table = SqlaTable(database=database, schema=schema, table_name=name)
        db.session.add(table)
        table.fetch_metadata()
    db.session.commit()


def set_dashboard_layout(dashboard):
    charts = sorted(dashboard.slices, key=lambda chart: chart.viz_type)
    position = {
        "DASHBOARD_VERSION_KEY": "v2",
        "HEADER_ID": {"id": "HEADER_ID", "type": "HEADER", "meta": {"text": "Покупки и возвраты"}},
        "ROOT_ID": {"id": "ROOT_ID", "type": "ROOT", "children": ["GRID_ID"]},
        "GRID_ID": {"id": "GRID_ID", "type": "GRID", "children": ["ROW-0"], "parents": ["ROOT_ID"]},
        "ROW-0": {
            "id": "ROW-0", "type": "ROW", "children": ["CHART-0", "CHART-1"],
            "parents": ["ROOT_ID", "GRID_ID"], "meta": {"background": "BACKGROUND_TRANSPARENT"},
        },
    }
    for index, (chart, width) in enumerate(zip(charts, (7, 5), strict=True)):
        chart_id = f"CHART-{index}"
        position[chart_id] = {
            "id": chart_id, "type": "CHART", "children": [], "parents": ["ROOT_ID", "GRID_ID", "ROW-0"],
            "meta": {"chartId": chart.id, "sliceName": chart.slice_name, "width": width, "height": 46},
        }
    dashboard.position_json = json.dumps(position)
    metadata = json.loads(dashboard.json_metadata)
    metadata["filter_bar_orientation"] = "HORIZONTAL"
    dashboard.json_metadata = json.dumps(metadata)


def setup_dashboard():
    from superset.connectors.sqla.models import SqlaTable, SqlMetric
    from superset.models.core import Database
    from superset.models.dashboard import Dashboard
    from superset.models.slice import Slice

    existing = db.session.query(Dashboard).filter_by(slug="receipts-demo").one_or_none()
    if existing:
        return

    uri = URL.create("postgresql+psycopg2", database="postgres", query={
        "host": os.environ["PGHOST"], "port": os.environ["PGPORT"]
    })
    database = Database(database_name="Учебные операции")
    database.set_sqlalchemy_uri(uri.render_as_string(hide_password=False))
    dataset = SqlaTable(
        database=database, table_name="operations", sql=(root / "operations.sql").read_text(),
        main_dttm_col="operation_date",
    )
    db.session.add(dataset)
    dataset.fetch_metadata()
    labels = {"merchant": "Магазин", "operation": "Вид операции", "operation_date": "Дата операции"}
    for column in dataset.columns:
        column.verbose_name = labels.get(column.column_name)

    for name, label, expression in [
        ("total", "Сумма, ₽", "sum(amount)"),
        ("sales", "Покупки, ₽", "sum(purchase_rub)"),
        ("refunds", "Возвраты, ₽", "sum(refund_rub)"),
        ("net", "Разница, ₽", "sum(purchase_rub - refund_rub)"),
    ]:
        dataset.metrics.append(SqlMetric(metric_name=name, verbose_name=label, expression=expression))
    db.session.flush()

    common = {"datasource": dataset.uid, "adhoc_filters": [], "time_range": "No filter",
              "granularity_sqla": "operation_date", "row_limit": 1000}
    bar = Slice(slice_name="Суммы по дням, ₽", viz_type="echarts_timeseries_bar", datasource_type="table",
                datasource_id=dataset.id)
    table = Slice(slice_name="Суммы по магазинам", viz_type="table", datasource_type="table",
                  datasource_id=dataset.id)
    db.session.add_all([bar, table])
    db.session.flush()
    bar.params = json.dumps(common | {
        "viz_type": bar.viz_type, "slice_id": bar.id, "x_axis": "operation_date",
        "time_grain_sqla": "P1D", "groupby": ["operation"], "metrics": ["total"],
        "show_legend": True, "x_axis_time_format": "%d.%m", "y_axis_format": ",.0f",
        "rich_tooltip": True,
    })
    table.params = json.dumps(common | {
        "viz_type": table.viz_type, "slice_id": table.id, "query_mode": "aggregate",
        "groupby": ["merchant"], "metrics": ["sales", "refunds", "net"],
        "show_cell_bars": False,
        "column_config": {metric: {"d3NumberFormat": ",.0f"} for metric in ("sales", "refunds", "net")},
    })

    filters = []
    for key, label in [("time", "Период"), ("merchant", "Магазин"), ("operation", "Вид операции")]:
        is_time = key == "time"
        filters.append({
            "id": f"NATIVE_FILTER-{key}", "type": "NATIVE_FILTER", "name": label,
            "description": "", "filterType": "filter_time" if is_time else "filter_select",
            "controlValues": {"enableEmptyFilter": False} if is_time else {"multiSelect": True},
            "targets": [{}] if is_time else [{"datasetId": dataset.id, "column": {"name": key}}],
            "defaultDataMask": {"extraFormData": {}, "filterState": {}, "ownState": {}},
            "cascadeParentIds": [], "scope": {"rootPath": ["ROOT_ID"], "excluded": []},
        })

    dashboard = Dashboard(
        dashboard_title="Покупки и возвраты", slug="receipts-demo", published=True,
        json_metadata=json.dumps({"native_filter_configuration": filters}),
        slices=[bar, table],
    )
    set_dashboard_layout(dashboard)
    db.session.add(dashboard)
    db.session.commit()


@app.before_request
def check_host():
    if request.host not in allowed_hosts:
        abort(400)
    if request.path == "/":
        return redirect("/demo/")


@app.get("/hse-sql.svg")
def logo():
    svg = (root / "hse-sql.svg").read_text()
    if request.args.get("dark") == "1":
        svg = svg.replace("#102D69", "#ffffff").replace('fill="white"', 'fill="#102D69"')
    return Response(svg, mimetype="image/svg+xml")


@app.get("/demo/")
def demo():
    if not current_user.is_authenticated:
        return redirect(url_for("AuthDBView.login", next=request.full_path))
    view = request.args.get("view", "overview")
    if view not in pages:
        abort(404)
    return render_template_string((root / "index.html").read_text(), view=view, src=pages[view])


if __name__ == "__main__":
    with app.app_context():
        setup_dashboard()
        setup_workspace()
        from analytics import setup_analytics
        setup_analytics()
    print(f"Дашборд: {origin}/demo/", flush=True)
    app.run(host="127.0.0.1", port=8088)
