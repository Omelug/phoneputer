"""Split settings.xml from OxygenOS OPS package into rawprogramN.xml + patchN.xml files for edl."""
with open('settings.xml', 'rt') as f:
    xml = f.read()

for intag, outtag in (('Program', 'rawprogram'), ('Patch', 'patch')):
    wraptag = 'data' if intag == 'Program' else 'patches'
    for pr in xml.split(f'<{intag}')[1:]:
        num, data = pr.split('>', 1)
        lines = filter(None, map(str.strip, data.split(f'</{intag}')[0].split('\n')))
        with open(f'{outtag}{num}.xml', 'wt') as f:
            print(f'<?xml version="1.0" ?>\n<{wraptag}>', file=f)
            for line in lines:
                print(' ', line, file=f)
            print(f'</{wraptag}>', file=f)
