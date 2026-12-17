import quality_report as qr


def rows(n: int, ids: int, ratio=lambda i: 0.5 + (i % 5) * 0.1, **kw):
    return [
        {
            "install_id": f"{i % ids:032x}",
            "state": "Khartoum",
            "city": "Omdurman",
            "chemistry": "gel",
            "year": 2026,
            "month": 11,
            "capacity_ratio": ratio(i),
            "safety_warnings": {"overVoltage": i % 4 == 0},
            **kw,
        }
        for i in range(n)
    ]


def test_19_tests_is_not_enough_data():
    (cell,) = qr.build_report(rows(19, 19))
    assert cell["count"] == qr.NOT_ENOUGH and cell["median_ratio"] == qr.NOT_ENOUGH


def test_20_tests_from_10_ids_shows_the_median():
    (cell,) = qr.build_report(rows(20, 10))
    assert cell["count"] == 20
    assert cell["median_ratio"] == 0.7  # median, not mean
    assert cell["share_below_0_6"] == 0.2
    assert cell["share_overVoltage"] == 0.25
    assert cell["quarter"] == "2026Q4"


def test_20_tests_from_9_ids_is_not_enough():
    (cell,) = qr.build_report(rows(20, 9))
    assert cell["count"] == qr.NOT_ENOUGH


def test_only_counted_rows_are_used():
    (cell,) = qr.build_report(rows(20, 10) + rows(30, 30, status="held"))
    assert cell["count"] == 20


def test_median_not_mean():
    (cell,) = qr.build_report(rows(20, 10, ratio=lambda i: 3.0 if i == 0 else 0.5))
    assert cell["median_ratio"] == 0.5


def test_markdown_has_no_finer_place_than_city():
    md = qr.to_markdown(qr.build_report(rows(20, 10)))
    assert "Omdurman" in md and "install_id" not in md
