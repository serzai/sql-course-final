import json
from pathlib import Path

from superset.connectors.sqla.models import SqlaTable, SqlMetric
from superset.extensions import db
from superset.models.core import Database
from superset.models.dashboard import Dashboard
from superset.models.slice import Slice


def setup_analytics():
    if db.session.query(Dashboard).filter_by(slug="purchase-analysis").first():
        return

    database = db.session.query(Database).filter_by(database_name="Учебные операции").one()
    dataset = SqlaTable(database=database, table_name="purchase_analysis",
                        sql=Path(__file__).with_name("analysis.sql").read_text(),
                        main_dttm_col="operation_date")
    db.session.add(dataset)
    dataset.fetch_metadata()
    labels = {"city": "Город", "merchant": "Магазин", "category": "Категория",
              "brand": "Бренд", "customer": "Клиент", "product": "Товар",
              "operator_name": "ОФД", "operation_date": "Дата"}
    for column in dataset.columns:
        column.verbose_name = labels.get(column.column_name)

    metrics = {
        "net": ("Расходы, ₽", "sum(sales - refunds)"),
        "purchases": ("Покупки, ₽", "sum(sales)"),
        "returns": ("Возвраты, ₽", "sum(refunds)"),
        "buyers": ("Покупатели", "count(distinct customer_id) filter (where purchase_id is not null)"),
        "orders": ("Покупок", "count(distinct purchase_id)"),
        "average": ("Средняя покупка, ₽", "sum(sales) / nullif(count(distinct purchase_id), 0)"),
        "coverage": ("С чеком", "count(distinct purchase_receipt)::numeric / nullif(count(distinct purchase_id), 0)"),
        "unmatched": ("Без чека, ₽", "sum(missing)"),
    }
    formats = {}
    for key, (label, expression) in metrics.items():
        formats[key] = ".1%" if key == "coverage" else ",.0f"
        dataset.metrics.append(SqlMetric(metric_name=key, expression=expression,
                                         verbose_name=label, d3format=formats[key]))
    db.session.flush()

    title = "Анализ покупок и возвратов"
    grid = {"id": "GRID_ID", "type": "GRID", "children": [], "parents": ["ROOT_ID"]}
    layout = {
        "DASHBOARD_VERSION_KEY": "v2",
        "HEADER_ID": {"id": "HEADER_ID", "type": "HEADER", "meta": {"text": title}},
        "ROOT_ID": {"id": "ROOT_ID", "type": "ROOT", "children": ["GRID_ID"]},
        "GRID_ID": grid,
    }
    charts = []

    def row(height, *cards):
        row_id = f"ROW-{len(grid['children'])}"
        grid["children"].append(row_id)
        children = []
        layout[row_id] = {"id": row_id, "type": "ROW", "parents": ["ROOT_ID", "GRID_ID"],
                          "children": children, "meta": {"background": "BACKGROUND_TRANSPARENT"}}
        for width, name, kind, options in cards:
            chart = Slice(slice_name=name, viz_type=kind, datasource_type="table", datasource_id=dataset.id)
            db.session.add(chart)
            db.session.flush()
            chart.params = json.dumps({
                "datasource": dataset.uid, "viz_type": kind, "slice_id": chart.id,
                "time_range": "No filter", "granularity_sqla": "operation_date",
                "adhoc_filters": [], "row_limit": 1000, **options,
            })
            charts.append(chart)
            key = f"CHART-{chart.id}"
            children.append(key)
            layout[key] = {"id": key, "type": "CHART", "children": [],
                           "parents": ["ROOT_ID", "GRID_ID", row_id],
                           "meta": {"chartId": chart.id, "sliceName": name, "width": width, "height": height}}

    def number(name, metric):
        return 3, name, "big_number_total", {"metric": metric, "header_font_size": 0.6, "y_axis_format": formats[metric]}

    def table(width, name, dimension, columns, limit=1000):
        return width, name, "table", {
            "query_mode": "aggregate", "groupby": [dimension], "metrics": columns,
            "order_by_cols": [], "timeseries_limit_metric": columns[0], "order_desc": True,
            "row_limit": limit, "show_cell_bars": False, "page_length": 10,
            "adhoc_filters": [{"expressionType": "SQL", "clause": "WHERE",
                               "sqlExpression": f"{dimension} is not null"}],
            "column_config": {key: {"d3NumberFormat": formats[key]} for key in columns},
        }

    row(18, number("Расходы, ₽", "net"), number("В среднем, ₽", "average"),
        number("Покупатели", "buyers"), number("С чеком, %", "coverage"))
    row(38, (12, "Покупки и возвраты по дням, ₽", "echarts_timeseries_line", {
        "x_axis": "operation_date", "time_grain_sqla": "P1D", "metrics": ["purchases", "returns"],
        "groupby": [], "show_legend": True, "x_axis_time_format": "%d.%m",
        "y_axis_format": ",.0f", "markerEnabled": True, "rich_tooltip": True,
    }))
    row(38, (6, "Расходы по категориям, ₽", "echarts_timeseries_bar", {
        "x_axis": "category", "orientation": "horizontal", "metrics": ["net"],
        "groupby": [], "show_legend": False, "show_value": True, "y_axis_format": ",.0f",
        "x_axis_sort": "net", "x_axis_sort_asc": True,
    }), table(6, "Магазины и полнота чеков", "merchant", ["orders", "coverage", "unmatched"]))
    row(44, table(6, "Товары по сумме расходов", "product", ["net", "buyers", "orders"]),
        table(6, "Бренды по сумме расходов", "brand", ["net", "buyers", "returns"]))
    row(44, table(7, "Покупатели по сумме расходов", "customer", ["net", "orders", "average"]),
        table(5, "Покупки по источнику чека", "operator_name", ["purchases", "orders"]))

    filters = []
    for key in ["time", "city", "merchant", "category"]:
        time = key == "time"
        filters.append({
            "id": f"NATIVE_FILTER-{key}", "type": "NATIVE_FILTER",
            "name": "Период" if time else labels[key], "filterType": "filter_time" if time else "filter_select",
            "controlValues": {} if time else {"multiSelect": True},
            "targets": [{}] if time else [{"datasetId": dataset.id, "column": {"name": key}}],
            "defaultDataMask": {"extraFormData": {}, "filterState": {}, "ownState": {}},
            "cascadeParentIds": [], "scope": {"rootPath": ["ROOT_ID"], "excluded": []},
        })
    metadata = {"native_filter_configuration": filters, "filter_bar_orientation": "HORIZONTAL",
                "label_colors": {"returns": "#ff895e", "Возвраты, ₽": "#ff895e", "Покупки, ₽": "#277eb2"}}
    db.session.add(Dashboard(dashboard_title=title, slug="purchase-analysis", published=True,
                             slices=charts, position_json=json.dumps(layout), json_metadata=json.dumps(metadata)))
    db.session.commit()
