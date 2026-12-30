from datetime import date

import pytest

from app.loans import is_overdue


def post(client, path, **form):
    return client.post(path, data=form, follow_redirects=True).get_data(as_text=True)


@pytest.mark.parametrize("path", ["/", "/books/", "/members/", "/loans/"])
def test_pages_load(client, path):
    assert client.get(path).status_code == 200


def test_health_and_version(client):
    assert client.get("/health").json == {"status": "ok"}
    assert client.get("/version").json == {"version": "test-abc1234", "built_by": "pytest"}


def test_add_and_search_book(client):
    assert "Added" in post(client, "/books/", title="Docker Deep Dive", author="Nigel Poulton", isbn="111", copies=1)
    page = client.get("/books/?q=poulton").get_data(as_text=True)
    assert "Docker Deep Dive" in page and "Clean Code" not in page


def test_book_validation(client):
    assert "are required" in post(client, "/books/", title="", author="x", isbn="1", copies=1)
    assert "are required" in post(client, "/books/", title="x", author="x", isbn="1", copies="-2")
    assert "already exists" in post(client, "/books/", title="x", author="x", isbn="9780132350884", copies=1)


def test_member_registration(client):
    assert "Registered Test Person" in post(client, "/members/", name="Test Person", email="TP@example.com")
    assert "already registered" in post(client, "/members/", name="Other", email="tp@example.com")
    assert "valid email" in post(client, "/members/", name="Other", email="nope")


def test_last_copy_cannot_be_lent_twice(client):
    # Book 3 is seeded with a single copy.
    assert "borrowed" in post(client, "/loans/", book_id=3, member_id=1)
    assert "No copies" in post(client, "/loans/", book_id=3, member_id=2)
    assert "Book returned" in post(client, "/loans/1/return")
    assert "not open" in post(client, "/loans/1/return")
    assert "borrowed" in post(client, "/loans/", book_id=3, member_id=2)


def test_loan_needs_real_book_and_member(client):
    assert "Choose a book" in post(client, "/loans/", book_id=999, member_id=1)
    assert "Choose a book" in post(client, "/loans/", member_id=1)


def test_overdue_rule():
    today = date(2027, 1, 15)
    assert is_overdue("2027-01-14", None, today)
    assert not is_overdue("2027-01-15", None, today)
    assert not is_overdue("2027-01-01", "2027-01-10", today)
