"""Campus Library: a small Flask app with books, members and loans modules."""
import os
import secrets

from flask import Flask, jsonify, render_template

from . import books, db, loans, members


def create_app(config=None):
    app = Flask(__name__)
    app.config.update(
        SECRET_KEY=os.environ.get("SECRET_KEY") or secrets.token_hex(32),
        DATABASE=os.environ.get("DATABASE_PATH", "library.db"),
        SEED_DEMO_DATA=os.environ.get("SEED_DEMO_DATA", "true").lower() == "true",
        APP_ENV=os.environ.get("APP_ENV", "development"),
        APP_VERSION=os.environ.get("APP_VERSION", "dev"),
        BUILT_BY=os.environ.get("BUILT_BY", "local"),
    )
    app.config.update(config or {})

    db.init_app(app)
    app.register_blueprint(books.bp)
    app.register_blueprint(members.bp)
    app.register_blueprint(loans.bp)

    @app.context_processor
    def release_info():
        return {key: app.config[key.upper()] for key in ("app_env", "app_version", "built_by")}

    @app.get("/")
    def dashboard():
        return render_template("dashboard.html", stats=loans.stats(), recent=loans.all_loans()[:5])

    @app.get("/health")
    def health():
        # Touches the database so that a broken data layer fails the check too.
        db.get_db().execute("SELECT 1 FROM books LIMIT 1")
        return jsonify(status="ok")

    @app.get("/version")
    def version():
        return jsonify(version=app.config["APP_VERSION"], built_by=app.config["BUILT_BY"])

    return app
