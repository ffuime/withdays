import csv
import io
import json
import os
import sys
import urllib.request
import re


def half(text):
    return re.sub('[０-９Ａ-Ｚａ-ｚ]', lambda m: chr(ord(m.group(0)) - 0xFEE0), text)

out_dir = sys.argv[1]
cache = sys.argv[2]
base = 'https://raw.githubusercontent.com/PokeAPI/pokeapi/master/data/v2/csv/'
files = ['move_names', 'item_names', 'ability_names', 'pokemon_species_names', 'moves', 'types', 'type_names',
         'move_flavor_text', 'move_flag_map', 'move_targets']


def rows(name):
    path = os.path.join(cache, name + '.csv')
    if not os.path.exists(path):
        data = urllib.request.urlopen(urllib.request.Request(base + name + '.csv', headers={'User-Agent': 'Mozilla/5.0'}), timeout=120).read()
        io.open(path, 'wb').write(data)
    return list(csv.DictReader(io.open(path, encoding='utf-8')))


JA = ('1', '11')
EN = '9'


def table(name, key):
    english, japanese = {}, {}
    for row in rows(name):
        language = row['local_language_id']
        if language == EN:
            english[row[key]] = row['name']
        elif language in JA:
            if language == '1' or row[key] not in japanese:
                japanese[row[key]] = half(row['name']) if name != 'pokemon_species_names' else row['name']
    return {english[i]: japanese[i] for i in english if i in japanese}


names = {
    'moves': table('move_names', 'move_id'),
    'items': table('item_names', 'item_id'),
    'abilities': table('ability_names', 'ability_id'),
    'pokemons': table('pokemon_species_names', 'pokemon_species_id'),
}

type_ja = {}
for row in rows('type_names'):
    if row['local_language_id'] in JA:
        if row['local_language_id'] == '1' or row['type_id'] not in type_ja:
            type_ja[row['type_id']] = row['name']
move_ja = {}
for row in rows('move_names'):
    if row['local_language_id'] in JA:
        if row['local_language_id'] == '1' or row['move_id'] not in move_ja:
            move_ja[row['move_id']] = half(row['name'])
flavor = {}
for row in rows('move_flavor_text'):
    text = row['flavor_text'].replace('\n', '').replace('　', ' ')
    if row['language_id'] in JA and not any(p in text.replace(' ', '') for p in ('この技は使えません', 'このわざはつかえません')):
        current = flavor.get(row['move_id'])
        if current is None or int(row['version_group_id']) >= current[0]:
            flavor[row['move_id']] = (int(row['version_group_id']), text)
contact = {row['move_id'] for row in rows('move_flag_map') if row['move_flag_id'] == '1'}
targets = {'7': '自分', '9': '自分以外全員', '10': '相手1体', '11': '相手全体', '12': '全体', '13': '自分と味方', '14': '全体', '3': '味方1体', '4': '自分の場', '6': '相手の場', '8': 'ランダム1体'}
classes = {'1': '変化', '2': '物理', '3': '特殊'}

existing = json.load(io.open(sys.argv[3], encoding='utf-8'))['moves']
moves = {}
for row in rows('moves'):
    ja = move_ja.get(row['id'])
    if not ja or ja in existing or int(row['id']) >= 10000:
        continue
    entry = {'type': type_ja.get(row['type_id'], ''), 'category': classes.get(row['damage_class_id'], '変化')}
    if row['power']:
        entry['power'] = int(row['power'])
    if row['accuracy']:
        entry['accuracy'] = int(row['accuracy'])
    if row['pp']:
        entry['pp'] = int(row['pp'])
    entry['effect'] = flavor.get(row['id'], (0, ''))[1]
    entry['target'] = targets.get(row['target_id'], '相手1体')
    if row['id'] in contact:
        entry['remarks'] = '接触'
    if row['priority'] and row['priority'] != '0':
        entry['priority'] = int(row['priority'])
    moves[ja] = entry

for name, obj in (('names_all.json', names), ('moves_all.json', moves)):
    io.open(os.path.join(out_dir, name), 'w', encoding='utf-8', newline='\n').write(json.dumps(obj, ensure_ascii=False, separators=(',', ':')) + '\n')
print({k: len(v) for k, v in names.items()}, 'extra moves', len(moves))
print('sample', names['items'].get('Choice Band'), names['items'].get('Heatranite'), names['moves'].get('Wring Out'), names['pokemons'].get('Grafaiai'))
