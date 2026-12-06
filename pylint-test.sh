#!/usr/bin/env bash

# Testar todos os arquivos python
source venv/bin/activate
pylint $(find . -path ./venv -prune -o -name '*.py' -print)
