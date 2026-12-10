#!/usr/bin/env python3
"""Convert Dunkin's U.S. nutrition PDF to the app's offline menu resource.

Run with `uv run --with pdfplumber Scripts/import-dunkin-menu.py GUIDE.pdf`.
Review any changed column schema before updating the bundled data.
"""

import json
import sys

import pdfplumber


def extract(path):
    headers = [
        'Serving Size', 'Calories', 'Total Fat (g)', 'Saturated Fat (g)',
        'Trans Fat (g)', 'Cholesterol (mg)', 'Sodium (mg)', 'Total Carb (g)',
        'Dietary Fiber (g)', 'Total Sugars (g)', 'Added Sugars (g)', 'Protein (g)',
        'Vitamin D (mcg)', 'Potassium (mg)', 'Calcium (mg)', 'Iron (mg)',
    ]
    nutrients = [
        'saturated-fat', 'trans-fat', 'cholesterol', 'sodium', 'fiber',
        'sugars', 'added-sugars', 'vitamin-d', 'potassium', 'calcium', 'iron',
    ]
    rows = {}
    with pdfplumber.open(path) as pdf:
        for page in pdf.pages:
            for header, *data in page.extract_tables():
                if [' '.join(cell[::-1].split()) for cell in header[1:]] != headers:
                    raise ValueError(f'Unexpected columns on page {page.page_number}: {header}')
                category = ' '.join(header[0].split())
                if category.startswith('Packaged'):
                    continue
                for name, size, *values in data:
                    name, size = ' '.join(name.split()), ' '.join(size.split())
                    if not any(values):
                        continue
                    energy, fat, saturated, trans, cholesterol, sodium, carbs, fiber, sugars, added, protein, d, k, ca, fe = (
                        float(value.replace(',', '')) if value else None for value in values
                    )
                    if energy is None or not name or not size:
                        raise ValueError(f'Incomplete menu row on page {page.page_number}: {name}')
                    details = dict(zip(nutrients, [saturated, trans, cholesterol, sodium, fiber, sugars, added, d, k, ca, fe]))
                    row = dict(name=name, size=size, category=category, calories=energy, protein=protein,
                               carbs=carbs, fat=fat, nutrients={key: value for key, value in details.items() if value is not None})
                    key = (name, size)
                    if rows.setdefault(key, row) != row:
                        raise ValueError(f'Conflicting values on page {page.page_number}: {key}')
    if not rows:
        raise ValueError('No menu rows found')
    return [row for _, row in sorted(rows.items())]


if __name__ == '__main__':
    records = [json.dumps(row, ensure_ascii=False, separators=(',', ':')) for row in extract(sys.argv[1])]
    print('[\n' + ',\n'.join(records) + '\n]')
