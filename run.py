#!/usr/bin/env python3
"""Build the tables and run the analytics queries"""
import os, re, duckdb

os.chdir(os.path.dirname(os.path.abspath(__file__)))  # this finds files everywhere in the repo
con = duckdb.connect()

# build all tables
con.execute(open("sql/01_transform.sql").read())

# run each analytics query and print it
sql = re.sub(r"--[^\n]*", "", open("sql/02_analytics.sql").read())
for query in sql.split(";"):
    if query.strip():
        print("-" * 60)
        print(con.sql(query))
