@echo off & goto :run
"""
:run
setlocal
rem Spider Diagram, all in one file. These first lines find Python 3 and run this same file with it;
rem everything after them is the Python program, with the app packed inside.
set "CHECK=import sys; sys.exit(sys.version_info < (3, 8))"
py -3 -c "%CHECK%" >nul 2>&1
if not errorlevel 1 goto :with_py
python -c "%CHECK%" >nul 2>&1
if not errorlevel 1 goto :with_python
echo.
echo Spider Diagram needs Python 3.8 or newer.
echo Get it free from https://www.python.org/downloads/ and, while installing, tick "Add python.exe to PATH".
echo Then open Spider Diagram again.
echo.
pause
exit /b 1
:with_py
py -3 -x "%~f0" %*
if errorlevel 1 pause
exit /b
:with_python
python -x "%~f0" %*
if errorlevel 1 pause
exit /b
"""
__doc__ = """Spider Diagram launcher.

Serves the app on localhost and opens it in your browser, giving it real file handling that
browsers like Firefox can't do on their own: Save overwrites the current file, and Save as /
Open / Export show a native file dialog (macOS: Finder dialogs; Linux: zenity or kdialog;
Windows and elsewhere: Tk, which shows the system's own dialogs). Works with Python 3.8 or newer.

    spider-diagram.py                  # start on the homepage listing all your diagrams
    spider-diagram.py notes.spider     # open a specific file
    spider-diagram.py --install        # Linux / Windows: add to the app menu (Start menu) and open
                                       #   .spider files with it when double-clicked
    spider-diagram.py --uninstall      # undo --install

Installing and updating also work from inside the app: the homepage offers to install, and when a
newer version has been published (see build.py), the app offers to update itself in one click.

build.py turns this file plus index.html into single-file versions (dist/spider-diagram-linux,
dist/spider-diagram-mac.command and dist/spider-diagram-windows.cmd) that carry the app inside them.

The homepage lists .spider files found in your library folders (~/Documents to begin with; add
more from the homepage) plus every diagram you've opened or saved here. That list is kept in
~/.config/spider-diagram/library.json.

The server stops by itself about two minutes after you close the tab.
"""
import base64, hashlib, html, json, logging, logging.handlers, os, platform, re, secrets, shutil, struct, subprocess, sys, tempfile, threading, time, webbrowser, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, urlsplit
from urllib.request import Request, urlopen

HERE = Path(__file__).resolve().parent
# build.py fills these in for the single-file versions; when None, index.html and icon.svg next to this file are used.
EMBEDDED_HTML = (
    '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'
    'ANqD9/fYI1vbg3vj9GVrmX+g73Z0T5/Q/9Xxj61f8I/79HB3+ojfWvhn52J6u++aCNg+gXfhid/f2W9H/D5nvw3rYFvFb9fs9/Rm'
    '/2gXvz1QewMv89vJ/H7sHhzR+wTE7mvUObh5TOAjPJ083NZvrglLffzT3To42brubx9s7R3d3974ffF0pwGo333UsKUnhm+BZ2cI'
    '+Ipq19iTiWM4FLd2LvH98wH8icJ2qr0Uvu+2B93hXjIZ8ObDEO6ff/fg++ktXNpr4+VRJ4F/e/54drbYePa6W52X7cnWN/jc2nbx'
    '+uWP7fHWt5Ot4z4Mevdw62Rr63Vrt1PVX7YBf9e720hsL9d78Lm//eP62/bLy+H2S/dg+6V1vPPydLL3o3W5N9g737vYu9ofvNzt'
    'vf4w9y/2Lr7t7N1/G6jWwWurt/fadY52Du2j7Rf74LXJ2v5xDe11ob3a4c5Wzd7f3rs+GNTsn/u/WYXhXuxs7b5s3fZ3ty4B+wMA'
    '/XVvu9r6sfXthdYW9A3XUv+c7G3/uD/Y6h9UX7e21vdw7bz8gGd/AHzXh1ti5VzsD7b6J3t7/etvh1f7F93r/Z2+CYR5ceKc6EfT'
    'p87e9dHu0WW/3709VE/3nsYHr9fG+Qv2DUSE63GfrV35n70d6Gt/u989xOdOB3C/vwcw/gAcn+zFfW/D+32C8xL63r6+3X/tP3wb'
    'bL9C38HBRe3yfLu1/eP2RD26CicHVb0PU/myh+Pf3fuxVd06G2nfRhf918b3t7fRXvvi+fr+5NveFV18ub84vzbdb7vbg//cd35c'
    '3++dHI6eTy+H4e7tzsC9PGo8Xo+CLa1/cujxy1svju1r382X0/vdnf/57/fh9u7RxYW/++MaMHI5jfb0/un21bU5GPyn+FY1v39/'
    'bjyNRqPb0U3z6eLgerp+/hKMO71Lzbw0n93m8/XZuNZ8DDvbvqn9cLT1YXTdvDk714f69PV059Hovk6Mh/r1q2qFb2rv9so2L/zT'
    '6vWDMXH9x9G6cdvVnNa2d/d0+TweDqceKM696cnUG1m369Hw0Hnt9Gre5VZrOJ2Y54HbGOmNmv/47AyPqi87b2da2PxuWp3BzfXb'
    'jfF23jys22317enabweHkfbyfHzVerupewf128PJ+vnD8+hq/eFMO387a51Pob+xa5qN6+fR3eTiuvl2ohr6sDG6Dx7Xn51j9/zq'
    'xXhoHT0OGvuPx/rFS9M9b5y8XZx7B8Fr++otgmmz9t/udo4urm6e7q3ze69z02kd/VDPRs1jfzy+H4a11l3LDAbq6/nZUWP0uH5x'
    '9GL3Rlp1a7zenFwYV+qVIRA+rD30/aG67X83H69PDuVvW6PnnW9712yV/wAq+cevV5jQgfkMlHCh3dxe7Dbv9fOraHA8ORxdP1tu'
    'dDrpNHa3tLvr79b5S3N8czP1nYfm+vP5N3v7qWafnt30/PC1Gn0/bb/eHlwM7qPTaO/KsvWot3/1fevcvTueNscPvWBijKyb6/HD'
    '+cPx/hAm3zE6g4sDYJKv0wZKUXfdD7dPeoeX7c7INKz2jj24et7dqzsvbvUxiI7Pno9CbzjQzl716KZx8+yOR9Xtu5Nr7UK/Utf3'
    'Wr3Wlqquj2v7Z52B9mPijGqvxmv77dGikfauds+PrvO50/Zg/5Qeuj4J/gP445VlHauj6OnGdp+vq9fa8Tet0X2+9A7H6nFDO666'
    'Vb07il6vbu78s4v989OL88H+9dW53/EeGvcgILST9kR9Mvpb58OX9i2XPM8X359vLuz69f3B69PNqPPadM314PLZnb5d3HTH1+p1'
    'tz48fJx877jX1+obTGu/ZhBIB5r69nqUB/D+t617xtLuT7d/cJaGv+Epc0vd/9Y/hQdO8QH4uT34h97f0fetu4OpeTzxL2xjeu7C'
    '9dsu0Nm0c3ozrO+Onp17b+z1745vps/a3b510rp3vWv12b35fnMY+BOzf3rzenbvfj96NG4ezm/uat+08+H5XbQ3aZy62n1bPztY'
    'D9t7r1q19/zUNtXmeVTXhsfRwfno8flpa0t9RWVvSzPOjPaJdXz6vXobNKtbOyfG0US9b4/MhtZ6an/3zh/2p+Oq/Ty+aTfWa+0d'
    'fVu3xg/jh6uhcV+9iqa1punXj8f1t/rBSfPSHF096kevjaP1s0B9bA3PkHucbpm7hut534+iLXPn8ce3PmcrcAMkUecHXINPvEFy'
    'ygd1tyN+CA7ERBU2wAXYf+wT28PasNeNDt391/3Abze+neJD2vrIvHNM76H95l5f3Fw1Xo2rt/60e3c8uXft6sPz9bARPdjn3Wbg'
    'HE4GN/q+erN/Af+f2VrffLHth7tw8vrc8O4nb1cHNycXN+vtI7UdmHrzamd8Wxva05t1dVgNxnpjzx6Ph97b9Uvr8alj7ZyaF2Zj'
    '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'
    '6AMhrRhVknO01hf5tnx32nRTH42XhF4bn6+IqsawGMFSPD5fGpDKE7z18XmIhiSf+0FV7gfhU0pGDhHmcTFQ1g5E2WWPq90ZxCD1'
    'Zlcg25NZabE76WvHmB1z2SrS6q7eBcUFosceFyiPoKStYf6uxQamjPuhHqlgmK1BR+Gf/PTT239+9ur185cvcJFub21/1Xuw3dv6'
    'p96Dz798IPOHAj//9O2TN8/e/vyKUWXp2LCzuTkfXPZOR4uzi6OLMp8fm1JVdvnmLz9+M4D6clPtXhvGy22Cdd4cyiptCmmCDnBw'
    'JLzuk9mMUpJN0U7cp67r744LgX88mD7XKfSPbEoBS+QTUGQd3fMXr988+eGHt6/fvHz1DH1PO7QzLTbs440CPoTSrQo4YlwMhk/Q'
    'yygr1fcvX79x2I5oBKqAGcxG7dam/HeTr1qdirWPJ8d91XPLj5welZkWUhIvDogKVzWQQPmFZl1dNn96GF1J8nD5nJsVNC+Js44K'
    '5J74VrbIuJjRCw9biPbhd1C6V+uOavxOKONHVfjP1r2meuEsp399K9PRrr4Wgt01tb+1/vQsl9PdCeT4XnVKLULFfwB+TB8Ndywu'
    'JIOdyqpPhyU9NhAgdcwUP0zZBzOLdP2CLJS+Y2AKWWSIsspHUfFNDkbGbJshtifRYuAcBl8LwySsI/Rjz0Xwasuavn397NkLJwW2'
    'bZyl+44JO6QLIgWRKaVD92ixo1FImVOSafMQuPoKITVkUIgZBDZxYzGaCEPntUxW5Z6rGxupNv872T1+/Opi2nFz/M1iSmnOxT1E'
    'HJLWqNyQln38mXh0ZWV03VozapmITwNiXNnG0MsJD+x8v1SvX0eNqwvsNEy1iFvH2Bs/s5BdNN1s+8utLR+xf/EcV55wBis++Hwr'
    '/9wtT3HikndqBDIjvRYR+mLG4CVM5TwZTS8WTCTL/Mw3Prmum5MGGmRzs1HmOdRs0t4/u90wsK3w85uncERT2wyWV+M4XSLEFIJN'
    '7WRKtx/0trZ7D7748nPEqM7WtrMXxTu+WouQkfFBe9cNO7XVqmIkgTMffvjipnPQkz8Ohv7fTSYpAZAtIM8mYYetOxftvI3/9KT7'
    '7XUotbpMJqh5z9c1CyE1vbKJcpQ03bFP4gfGeTi4Qqb4C9nTVO9PhNiIyNiiRCW/r/LBPCmA+fmPciYQLunNUyjgDeh080lIhDsu'
    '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'
    '7AKPDBC8e5s0y9jIBr6z9d7jdElDp7nMlkzgN5B6pLqn45FM6iu5w9pQ73/IOKqdjF4zvyDHXNfGa8++zznsm0jD/Mt8MAMEncnt'
    'dFbMn2MyeN9+sN2Nass25JhoGeS7CbnrmmuzVLNN1VlHUJ+VSiu8+cRCasoGfHmkG7YdT1kH7vZ43I7mRhaeDjYXCx7KWz7USQaR'
    'GPz/3X1LcxzJtd6ev6LAmevuFptNcEaj6wsQhPnU0OLrEhiNZV5arO4uACU0ulpd3QQxDER4pY29sOMutPHaG+/tvfVP5pf4fN85'
    '+ahXA+SV7AgrQsNGVVZWVubJk+f5HZd1V2q4zzBcecp8rJ3kbU8Xo/eOJNm0ai4zy7iovEwd/GYB5z6vS/wosStC680dYdGnSXoM'
    'SY3HrPNwkSUrQ66K61UHISmIGUVFeIUySF7Z2mp1wlZiA+peeku+PWGhWW8tCrEHDP32172nRyPoNTC88unMT1uvHL1gAaynihMb'
    'L3TCLH4P6q1bjyI/jvKiJGgIDJQ/ckeXag/d9xaqmqKxnzzTIsxgEpSjWD/e/N8uo1kjdekct1IPKmTBCkCbgArSsRHU2WGv/V5Z'
    '6/Kv8NpKvLK9u8alLS3d5/UHqb4uBeVuicwC11xvdyC1u61d3PXGBYoWJ5tuJS/dDhjql1fnLYSEhnXqRdN83R6qU96rGA6qEl4Q'
    'XnMXdlOPiHUhT/V57zzda1yhcwqTtl5fFm1d6n5vjUeobHR59G41JqfzxbUILlEamS/ZLxar2/l8UCuXJdzshDY6ES+xLdfzGaJr'
    'qYQKS6Slq0C0GRM/GC2wKBa3hXbx/rkcvaJDAH4kma6XrkqUBnSI8IQ3CP8olgyslVN5xrnz1OBEHgaNqJXVn+I7qvYcwTabyMHD'
    'N6GYlzdngc8GM+4CmAEYgVLr0EnSIgxNkAWrnksVGMD5Ees5P17Lm3Yj3C9uGGmoBkocThmg0UXo9AKJXoDnQzbIhwwpriSoodar'
    'QhUsjZuWtXG6lT5U8jNmF6GbUu8WR0cJP3Kuy4Grb2zhjgsGzBgG9KNZsZ4ezRBi8SOCsGVkqwzKs1DSHTdCrPnAKoQ5fULOD5QH'
    'W8rHyeTndITdoLamr+GawIAAiOs1VkmODcC/rKCIpguY4iMruFHNnFHa48J0SiWZqCTXmyevX705rIfg1XRjG8Lo/GzM+LsRw8uX'
    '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'
)
EMBEDDED_ICON = (
    'eNqNU02PmzAQve+vmHoPDVIx32RZQQ5VpZ5yqtQ7AQPuGhsZZ0n+fccmVN10Vyqy8MybN7w3Bsr5tYfLKORckcGY6TkIlmWhS0KV'
    '7oM4DMMAGQReOVu+qktFQgghT3GRwwNA+cn34cfEW6bhG697XY9QTxPwRslnMAMDLn0LCNUr2DnAd/F8HU9KYBlXyy50MKPwbLoM'
    '3DBQ0nVj6+cZddx1Emf2BeahbrnsodNqdJy21i/+qFpkNw2TBnaPafPUdp0HRjmG4P1g7ihxlifs5FHwfTdIy7r54JRKwSWr9XeN'
    'OpbL24oYLhiBS4TzE7iu2yVeM9wicriZLGejJlBdNzPjyjb3GyWUrsjNFwneZ0d37NXixi6Dt76c62CzXWrWGMD3E6Mjd194a4aK'
    '5OhhYPYA1lgjJ0oJdFyIipy12D3a4bxVpuzB6FrOndIjTm1DURu2i2KIYpp5MDe1wJTmeb73tqdIJZn1rtULQ98djnjL/JuLmEZ/'
    'IDtGU08V0eos2zfwL8Xlht+mbrhuBIPG2sapmuu64/kkaPm9ckIzV0eTd4w4XBnFX/V/Vfa23+kUHz4p/w9O+pHYVJsB8KM64qkW'
    'PzMaHaOUPkEU0kIkdO9HNDlGiUVSmooYA0yOWI5XxN+gwiLYBRnNoNgUyqA/PJT2tz08/AZluheo'
)
EMBEDDED_ICO = (
    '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'
    'a0HY54uPN/Cum670c5vvsWKRNZ9zQkeSdRKM2d27Ih/YE65FYB3j10so8Kc68j06K2YvJ9+G71v7saAcvacSZNEHfdW6R8J1DozZ'
    '3bdyFLAnfe6P/Y9WjGDyI3VVkyn00RuRNYCP3pQ6aw0AstJnZFvrAnYZe9VoYE/9WT6f70/Nk33Ewic+FlBGnYyV+nN6jNndv3oM'
    'sKf8fHzVKAo8OoPI2STPruWZNpdRh7Y0nrNjzO6BinE6cyStPSkq+Rr8+iY+z74QUEZdmntR8Jhj9UDl+M7M7rT3hKgaT8G62wT1'
    'bDbtvSAwZuegel5WmdnzzvGKzJ6XViCn2sijz+N3x9eY146xMKY8mwqqZ4QzQusntzCUY1owVnCdypnF8zLJNa2e0omZwThy+LzL'
    'YYzRKRz1rC4mh7emMI+poJrC3cwRxt5BoGM366wU3eLvlLjc2qjna1qoejKes3RmdKZ7B4GOzsHqyUZuZ+yzsp0qJ++y8/A8A7lo'
    'nTAL/66RU2Y9p/hW/HMKY44unJlxbaczs3r0PjOzRyHz/TQplL6sw3rmgbn4XJWrw//Xmbr64p7H6mf1dDGeNHFxX4fS0UtvMHWr'
    'OT7+vzOL8/mdopN1N87L68Tz6bpsz9V5jlwH3Y3z+vVmHAl/I25uH6a3ek+nTeh3jOnF89FCxpVortpS/SPy8PyqpW6W9ZtX5m9j'
    'oU7aWCbJPBc6C3muWcR44n4/adlYNXfCbyqcOU7Nld9TcfaIq+cy6tAGGcgm+D0m6CziuRzwxMZWX08tqwvltxqwBzXie50b71Bz'
    'R8Rdb7xD6mQvbJaBrMxrY+eJ0FnEczngiYtX5vmO5zcrKHjkrxLr43mpkud2qg1l1KENMs0S2xsX7wydRTxvAp6k878lw8n39maJ'
    '+8JvtsjvtnAZdWhrY74HnUU8HwIemRfFcJPQwvMYzxN3yv7VwSPvCyijDm2mXHx/0VnEcxngiZ3jDCaXbZzsLY65GOLtcKxdqyYI'
    'KKNO4jxZRmQltjBmnuQR3UuHAk/0/Mj72BzZX1T2Mf1gq8RQym+wPDFPkDg5rkObKYc+reZD0FnkLhsOPG6137DMURDrJfOaxpMq'
    'TuGtpymE48JzTZmDchl1ch8IGZZFH5nfmHqUziK+1weeyJ68w8n/hxqJNQQoIxbLW8Xn6+d/FVCWmC2Ra4rIYa4RmUdAZ5HXVgA8'
    'MXudYv7w7ELBjH/yrZkqe1UDlK14qRi5mHgk6Czie3XgiZ8j5CuMuUHw7aeJED/JoGzd/0fLxQKdRXwvDDxt33uPptC+V3heVy+g'
    'LPsjtn2fDZ1FfL9byLjavCcuH8P38T+j8N/fFFCWurbvo6GzkO9DezOOdvez4vtka70b5Xb3v4JO6J7Qie9TN2X7XpR11kG3sU6t'
    '8/3hzizea+4UneuM/ZrUfabO1IWrCx18P+RiPGnikr7VUzZBl6z5GvfR5r0VbZzWiWqm9ub7rkKmKE0KpS/rsO4JU9yHpSOv3mp5'
    'SO7ArPuwbyS+D+N7p8v5PqfgzKye5UwdU5sEtJWLLPqoNY/L+b7lbi6fTiNH+TT68H3U5Y0leQWNJX1PWzmnuE+Z3Ysa5/SO5KEi'
    'Jxh1c2NyU0+jb9P8/uWRXMN+dHbBYHI+Op/OrZ5mPZtHGXVoU3VWbmI5f9fXxuSuPb2QQnyd97//Gn9XDxRQRh3aWuW81fJ3bW10'
    '7pKz+jZ5lhr8/ANqWTlRQDnw6bvS1irnqbbl/ptq434vqTSf/Hu2UNC+X0BZ5bLE/R5SrXPx4NpIrsEQ9V24rIACf/kt+f64SUBZ'
    'nh1ym/UbKopa99JhtRJnvmQweZ+cTyGMefgv8gw0sOdlAWWp4zbIQNaITa/1LBtRK8+/+DvK//xy+d7CszJv7e0U5GsekDKen3Eb'
    'ZCBrPDOr5e+CWvO7wVc+nvxPlpBv/S38vcH3cR9uE1BGnbSxTNR3SS1fi2sj1+bRKm4RPMz3YqfsAspW/eqY63ttoHJcecLYtjWT'
    'KPRqlYBykpi2cp73F/C193TC+KOqcYrEsUmn0ZevZZfzNeduviacTiNG5TT68DXwcolF2Tjtcr6OFfC8tJypbYdykUWfLFyH/h+V'
    'j56/'
)    # Windows icon (icon.ico)
VERSION = '2026.12.07.1351'        # build.py stamps each build with its date and time, e.g. 2026.10.19.1534
UPDATE_URL = 'https://raw.githubusercontent.com/WMBanner/spider-diagram/main/dist/'        # build.py: where published builds live (a folder holding version.json); '' = no updates
PORT = int(os.environ.get('SPIDER_DIAGRAM_PORT') or 47615)   # fixed, so the browser's autosave survives restarts
TOKEN = secrets.token_urlsafe(24)  # only pages served by us know it, so other sites can't use the API
IDLE_EXIT = 120
DIAGRAM_SUFFIXES = {'.spider', '.json'}
SYSTEM = platform.system()   # 'Linux', 'Darwin' (macOS) or 'Windows'
DIAGRAM_FILTERS = [('Spider diagrams', ['*.spider', '*.json']), ('All files', ['*'])]
EXPORT_FILTERS = {  # kind -> (file-dialog filters, default extension)
    'png': ([('PNG images', ['*.png'])], '.png'),
    'md': ([('Markdown', ['*.md'])], '.md'),
    'txt': ([('Text files', ['*.txt'])], '.txt'),
    'docx': ([('Word documents', ['*.docx'])], '.docx'),
    'zip': ([('Zip archives', ['*.zip'])], '.zip'),
}

def config_dir():
    if SYSTEM == 'Windows':
        return Path(os.environ.get('APPDATA') or Path.home() / 'AppData' / 'Roaming') / 'Spider Diagram'
    return Path(os.environ.get('XDG_CONFIG_HOME') or Path.home() / '.config') / 'spider-diagram'


LOG = logging.getLogger('spider-diagram')


def log_path():
    return config_dir() / 'spider-diagram.log'


def setup_log():
    """A small log file next to the settings (two files of 256 KB at most): when the launcher starts,
    anything that goes wrong in it, and errors from the page. Handy to send along with a bug report."""
    try:
        config_dir().mkdir(parents=True, exist_ok=True)
        h = logging.handlers.RotatingFileHandler(log_path(), maxBytes=256_000, backupCount=1, encoding='utf-8')
        h.setFormatter(logging.Formatter('%(asctime)s %(levelname)s %(message)s'))
        LOG.addHandler(h)
        LOG.setLevel(logging.INFO)
    except OSError:
        pass   # no log is better than no app
    sys.excepthook = lambda *exc: LOG.critical('launcher crashed', exc_info=exc) or sys.__excepthook__(*exc)
    threading.excepthook = lambda a: LOG.error('thread %s failed', a.thread and a.thread.name, exc_info=(a.exc_type, a.exc_value, a.exc_traceback))


def documents_dir():
    """The user's Documents folder. On Windows, ask the system: it's often redirected into OneDrive."""
    if SYSTEM == 'Windows':
        try:
            import ctypes
            from ctypes import wintypes

            class GUID(ctypes.Structure):
                _fields_ = [('a', wintypes.DWORD), ('b', wintypes.WORD), ('c', wintypes.WORD), ('d', ctypes.c_ubyte * 8)]
            documents = GUID(0xFDD39AD0, 0x238F, 0x46AF, (ctypes.c_ubyte * 8)(0xAD, 0xB4, 0x6C, 0x85, 0x48, 0x03, 0x69, 0xC7))
            found = ctypes.c_wchar_p()
            if ctypes.windll.shell32.SHGetKnownFolderPath(ctypes.byref(documents), 0, None, ctypes.byref(found)) == 0:
                path = Path(found.value)
                ctypes.windll.ole32.CoTaskMemFree(found)
                if path.is_dir():
                    return path
        except Exception:
            pass
    docs = Path.home() / 'Documents'
    return docs if docs.is_dir() else Path.home()


CONFIG = config_dir() / 'library.json'
SKIP_DIRS = {'node_modules', '__pycache__', 'venv', 'site-packages', 'Trash'}
MAX_DEPTH, MAX_FILES = 6, 3000

last_seen = time.time()
live, closed_at = 0, None   # tabs connected right now, and when the last one went
lock = threading.Lock()
summaries = {}   # path -> ((mtime, size), summary): files are only re-read when they change
last_dir = documents_dir()


def applescript(text):
    return '"' + str(text).replace('\\', '\\\\').replace('"', '\\"') + '"'


def pick(mode, title, start_dir, suggested='', filters=None):
    """A native file chooser. mode: 'open', 'save' or 'folder'. Returns a path string, or None if cancelled."""
    start_dir, filters = str(start_dir), filters or []
    if SYSTEM == 'Darwin':
        where = f'default location (POSIX file {applescript(start_dir)})'
        ask = {'open': f'choose file with prompt {applescript(title)} {where}',
               'save': f'choose file name with prompt {applescript(title)} default name {applescript(suggested)} {where}',
               'folder': f'choose folder with prompt {applescript(title)} {where}'}[mode]
        # 'activate' brings the dialog in front of the browser; cancelling exits non-zero.
        r = subprocess.run(['osascript', '-e', 'activate', '-e', f'POSIX path of ({ask})'], capture_output=True, text=True)
        return r.stdout.strip() if r.returncode == 0 and r.stdout.strip() else None
    if SYSTEM != 'Windows' and shutil.which('zenity'):
        args = ['zenity', '--file-selection', f'--title={title}']
        if mode == 'folder':
            args += ['--directory', f'--filename={start_dir}/']
        elif mode == 'save':
            args += ['--save', f'--filename={Path(start_dir) / suggested}']
        else:
            args.append(f'--filename={start_dir}/')
        args += [f'--file-filter={label} | {" ".join(pats)}' for label, pats in filters if mode != 'folder']
        r = subprocess.run(args, capture_output=True, text=True)
        return r.stdout.strip() if r.returncode == 0 and r.stdout.strip() else None
    if SYSTEM != 'Windows' and shutil.which('kdialog'):
        spec = ' '.join(f'{" ".join(pats)}|{label}' for label, pats in filters)
        args = {'open': ['kdialog', '--title', title, '--getopenfilename', start_dir, spec],
                'save': ['kdialog', '--title', title, '--getsavefilename', str(Path(start_dir) / suggested), spec],
                'folder': ['kdialog', '--title', title, '--getexistingdirectory', start_dir]}[mode]
        r = subprocess.run(args, capture_output=True, text=True)
        return r.stdout.strip() if r.returncode == 0 and r.stdout.strip() else None
    try:   # Windows, or anything else: Tk's dialogs (bundled with most Python installs)
        import tkinter
        from tkinter import filedialog
    except ImportError:
        raise RuntimeError('No file dialog available here; on Linux, install zenity')
    root = tkinter.Tk()
    root.withdraw()
    root.attributes('-topmost', True)
    root.lift()
    root.focus_force()
    try:
        types = [(label, ' '.join(pats)) for label, pats in filters]
        if mode == 'open':
            chosen = filedialog.askopenfilename(parent=root, title=title, initialdir=start_dir, filetypes=types)
        elif mode == 'save':
            chosen = filedialog.asksaveasfilename(parent=root, title=title, initialdir=start_dir, initialfile=suggested, filetypes=types)
        else:
            chosen = filedialog.askdirectory(parent=root, title=title, initialdir=start_dir)
    finally:
        root.destroy()
    return chosen or None


def dialog(title, save=False, suggested=None, kind=None):
    """Choose a diagram (kind=None) or export file; returns a Path or None if cancelled."""
    global last_dir
    filters, ext = EXPORT_FILTERS[kind] if kind else (DIAGRAM_FILTERS, '.spider')
    chosen = pick('save' if save else 'open', title, last_dir, suggested or '', filters)
    if not chosen:
        return None
    p = Path(chosen)
    if save and not p.suffix:
        p = p.with_suffix(ext)
    last_dir = p.parent
    return p


def reveal(p: Path):
    """Show a file in the system file manager."""
    if SYSTEM == 'Darwin':
        args = ['open', '-R', str(p)]
    elif SYSTEM == 'Windows':
        args = ['explorer', '/select,', str(p)]
    else:
        args = ['xdg-open', str(p.parent)]
    subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)


def write_atomic(path: Path, data: bytes):
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix='.' + path.name, suffix='.tmp')
    try:
        with os.fdopen(fd, 'wb') as f:
            f.write(data)
        os.replace(tmp, path)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise


def diagram_path(raw) -> Path:
    p = Path(raw or '').expanduser()
    if not p.is_absolute() or p.suffix.lower() not in DIAGRAM_SUFFIXES:
        raise ValueError('Only .spider files can be saved or opened this way')
    return p


def info(p: Path, **extra):
    return {'path': str(p), 'name': p.name, **extra}


# ---------- library ----------

def tiny_png():
    """A 1x1 grey PNG: stands in for bubble pictures in homepage thumbnails (keeps the list light)."""
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
    png = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 1, 1, 8, 2, 0, 0, 0))
           + chunk(b'IDAT', zlib.compress(b'\x00\xc4\xc4\xc4')) + chunk(b'IEND', b''))
    return 'data:image/png;base64,' + base64.b64encode(png).decode()


PLACEHOLDER_IMG = tiny_png()
PREVIEW_KEYS = ('text', 'x', 'y', 'parent', 'kind', 'color', 'order', 'collapsed', 'bold', 'italic', 'size', 'shape', 'fill', 'imgSize', 'line')


def load_config():
    try:
        cfg = json.loads(CONFIG.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        cfg = {}
    if not isinstance(cfg.get('folders'), list):
        docs = documents_dir()
        cfg['folders'] = [str(docs)] if docs != Path.home() else []
    if not isinstance(cfg.get('recent'), list):
        cfg['recent'] = []
    return cfg


def save_config(cfg):
    CONFIG.parent.mkdir(parents=True, exist_ok=True)
    write_atomic(CONFIG, json.dumps(cfg, indent=1).encode())


def remember(p: Path):
    """Note a diagram you've opened or saved, so the homepage lists it wherever it lives."""
    with lock:
        cfg = load_config()
        cfg['recent'] = [str(p)] + [r for r in cfg['recent'] if r != str(p)][:199]
        save_config(cfg)


def scan(folder: Path):
    """.spider files under a folder, skipping hidden and bulky directories."""
    base = len(folder.parts)
    for root, dirs, files in os.walk(folder):
        depth = len(Path(root).parts) - base
        dirs[:] = [] if depth >= MAX_DEPTH else [d for d in dirs if not d.startswith('.') and d not in SKIP_DIRS]
        for f in files:
            if f.endswith('.spider'):
                yield Path(root) / f


def strip_html(text):
    """Notes as plain text: block tags become spaces, inline ones (bold, links…) just disappear."""
    text = re.sub(r'</?(p|div|li|h\d|br|tr|td|th|blockquote|pre|hr|ul|ol|table)\b[^>]*>', ' ', text or '', flags=re.I)
    return re.sub(r'\s+', ' ', html.unescape(re.sub(r'<[^>]+>', '', text))).strip()


def summarize(p: Path):
    """Title, counts, searchable text and a lightweight copy for the thumbnail (no pictures, no notes)."""
    st = p.stat()
    key = (st.st_mtime_ns, st.st_size)
    cached = summaries.get(str(p))
    if cached and cached[0] == key:
        return cached[1]
    data = json.loads(p.read_text(encoding='utf-8'))
    if not isinstance(data, dict):
        return None
    # Version 3+ keeps bubbles under "bubbles" (several main ideas possible); older files under "nodes"
    # with bubble 0 as the one centre. The app itself upgrades files; here we only need to read them.
    key_name = 'bubbles' if isinstance(data.get('bubbles'), dict) else 'nodes'
    nodes = data.get(key_name)
    if not isinstance(nodes, dict) or not nodes or (key_name == 'nodes' and not isinstance(nodes.get('0'), dict)):
        return None
    texts, preview, with_notes = [], {}, 0
    for k, n in nodes.items():
        if not isinstance(n, dict):
            continue
        if isinstance(n.get('text'), str):
            texts.append(n['text'])
        notes = n.get('notes') if isinstance(n.get('notes'), str) else ''
        note_text = strip_html(notes)
        if note_text:
            texts.append(note_text)
        pn = {key: n[key] for key in PREVIEW_KEYS if key in n}
        if isinstance(n.get('img'), dict):
            pn['img'] = {'src': PLACEHOLDER_IMG, 'w': n['img'].get('w', 4), 'h': n['img'].get('h', 3)}
        if note_text or '<img' in notes or '<table' in notes:
            pn['notes'] = '<p>notes</p>'
            with_notes += 1
        preview[k] = pn
    if key_name == 'nodes':
        mains = [nodes['0']]
    else:
        def sort_key(item):
            k, n = item
            order = n.get('order')
            return (order if isinstance(order, (int, float)) else int(k) if str(k).isdigit() else 0, str(k))
        mains = [n for k, n in sorted(nodes.items(), key=sort_key)
                 if isinstance(n, dict) and n.get('parent') is None and n.get('kind') != 'free']
    names = [' '.join(m['text'].split()) if isinstance(m.get('text'), str) and m['text'].strip() else 'Untitled' for m in mains]
    if isinstance(data.get('title'), str) and data['title'].strip():   # the diagram's own name, if it has one
        title = ' '.join(data['title'].split())[:200]
    elif not names:
        title = p.stem
    elif len(names) <= 3:   # matches docTitle() in the app
        title = ', '.join(names[:-1]) + ' and ' + names[-1] if len(names) > 1 else names[0]
    else:
        title = f"{', '.join(names[:2])} and {len(names) - 2} more"
    links = data.get('links') if isinstance(data.get('links'), dict) else {}
    preview = {key_name: preview, 'links': links, 'settings': data.get('settings', {}), 'nextId': data.get('nextId', 1)}
    for k in ('format', 'version'):   # so the app knows which version to upgrade the thumbnail from
        if k in data:
            preview[k] = data[k]
    summary = {
        'path': str(p), 'name': p.name, 'folder': str(p.parent), 'mtime': st.st_mtime, 'bytes': st.st_size,
        'title': title, 'count': len(preview[key_name]), 'notes': with_notes, 'mains': max(1, len(mains)),
        'links': len(links), 'text': '\n'.join(texts)[:50000], 'preview': preview,
    }
    summaries[str(p)] = (key, summary)
    return summary


def library():
    with lock:
        cfg = load_config()
        paths = {}
        for folder in cfg['folders']:
            f = Path(folder)
            if f.is_dir():
                for p in scan(f):
                    paths[str(p)] = p
                    if len(paths) >= MAX_FILES:
                        break
        alive = [r for r in cfg['recent'] if Path(r).is_file()]
        if alive != cfg['recent']:   # forget recent files that have since been deleted or moved
            cfg['recent'] = alive
            save_config(cfg)
        for r in alive:
            paths.setdefault(r, Path(r))
    files = []
    for p in paths.values():
        try:
            s = summarize(p)
        except (OSError, ValueError):
            continue
        if s:
            files.append(s)
    files.sort(key=lambda s: s['mtime'], reverse=True)
    return {'folders': cfg['folders'], 'home': str(Path.home()), 'files': files}


def route(path, req):
    if path == '/api/ping':
        return {'ok': True}
    if path == '/api/open':
        p = dialog('Open spider diagram')
        if not p:
            return {'cancelled': True}
        text = p.read_text(encoding='utf-8')
        remember(p)
        return info(p, text=text)
    if path == '/api/open-path':
        p = diagram_path(req.get('path'))
        text = p.read_text(encoding='utf-8')
        remember(p)
        return info(p, text=text)
    if path == '/api/save':
        p = diagram_path(req.get('path'))
        write_atomic(p, req['data'].encode('utf-8'))
        remember(p)
        return info(p)
    if path == '/api/save-as':
        p = dialog('Save spider diagram as', save=True, suggested=req.get('suggested'))
        if not p:
            return {'cancelled': True}
        write_atomic(p, req['data'].encode('utf-8'))
        remember(p)
        return info(p)
    if path == '/api/library':
        return library()
    if path == '/api/library/add-folder':
        folder = pick('folder', 'Add a folder to your library', Path.home())
        if not folder:
            return {'cancelled': True}
        folder = str(Path(folder))   # drops the trailing slash macOS adds
        with lock:
            cfg = load_config()
            if folder not in cfg['folders']:
                cfg['folders'].append(folder)
                save_config(cfg)
        return library()
    if path == '/api/library/remove-folder':
        with lock:
            cfg = load_config()
            cfg['folders'] = [f for f in cfg['folders'] if f != req.get('path')]
            save_config(cfg)
        return library()
    if path == '/api/reveal':
        p = diagram_path(req.get('path'))
        if not p.is_file():
            raise ValueError('That file no longer exists')
        reveal(p)
        return {'ok': True}
    if path in ('/api/export', '/api/export-png'):
        kind = req.get('kind', 'png')
        if kind not in EXPORT_FILTERS:
            raise ValueError('Unknown export type')
        p = dialog('Export ' + ('PNG' if kind == 'png' else 'outline'), save=True, suggested=req.get('suggested'), kind=kind)
        if not p:
            return {'cancelled': True}
        write_atomic(p, base64.b64decode(req['data']))
        return info(p)
    if path == '/api/about':
        return about()
    if path == '/api/log':   # errors from the page, for the log file
        for e in (req.get('entries') or [])[:20]:
            LOG.error('page %s: %s%s', str(e.get('where', ''))[:80], str(e.get('message', ''))[:500],
                      ('\n  ' + str(e.get('stack', ''))[:2000].replace('\n', '\n  ')) if e.get('stack') else '')
        return {}
    if path == '/api/log/show':
        LOG.info('log shown')
        reveal(log_path())
        return {'path': str(log_path())}
    if path == '/api/install':
        return {'message': install()}
    if path == '/api/update/check':
        return check_update()
    if path == '/api/update/apply':
        return apply_update()
    raise LookupError('unknown endpoint')


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def host_ok(self):
        # Blocks DNS-rebinding: the page must be addressed as localhost.
        return self.headers.get('Host') in (f'127.0.0.1:{PORT}', f'localhost:{PORT}')

    def send(self, code, body, ctype='application/json'):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(data)))
        self.send_header('Cache-Control', 'no-store')
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        global last_seen
        if not self.host_ok():
            return self.send(403, {'error': 'forbidden'})
        if self.path.startswith('/api/alive?'):
            return self.alive()
        if self.path.split('?')[0] not in ('/', '/index.html'):
            return self.send(404, {'error': 'not found'})
        last_seen = time.time()
        html = app_html()
        html = html.replace('<!--spider-host-->', f'<script>window.SPIDER_HOST = {json.dumps({"token": TOKEN})};</script>', 1)
        self.send(200, html.encode(), 'text/html; charset=utf-8')

    def alive(self):
        """Each open tab keeps this connection open. Closing the tab (or the browser) drops it, which is
        how the launcher knows when nothing is using it any more, whatever the browser."""
        global live, closed_at
        if parse_qs(urlsplit(self.path).query).get('token') != [TOKEN]:
            return self.send(403, {'error': 'forbidden'})
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.send_header('Cache-Control', 'no-store')
        self.end_headers()
        with lock:
            live += 1
        try:
            while True:
                self.wfile.write(b': still here\n\n')
                self.wfile.flush()
                time.sleep(1)
        except OSError:
            pass
        finally:
            with lock:
                live -= 1
                if not live:
                    closed_at = time.time()

    def do_POST(self):
        global last_seen
        if not self.host_ok():
            return self.send(403, {'error': 'forbidden'})
        if self.headers.get('X-Spider-Token') != TOKEN:
            return self.send(403, {'error': 'forbidden'})
        last_seen = time.time()
        try:
            req = json.loads(self.rfile.read(int(self.headers.get('Content-Length') or 0)) or b'{}')
            self.send(200, route(self.path, req))
        except LookupError as e:
            self.send(404, {'error': str(e)})
        except Exception as e:
            LOG.exception('%s failed', self.path)
            self.send(500, {'error': str(e)})


def unpack(blob, text=True):
    data = zlib.decompress(base64.b64decode(''.join(blob)))
    return data.decode('utf-8') if text else data


def app_html():
    return unpack(EMBEDDED_HTML) if EMBEDDED_HTML else (HERE / 'index.html').read_text(encoding='utf-8')


# ---------- Linux desktop integration ----------

DATA = Path(os.environ.get('XDG_DATA_HOME') or Path.home() / '.local' / 'share')
INSTALLED = {
    'program': Path.home() / '.local' / 'bin' / 'spider-diagram',
    'desktop': DATA / 'applications' / 'spider-diagram.desktop',
    'mime': DATA / 'mime' / 'packages' / 'spider-diagram.xml',
    'icon': DATA / 'icons' / 'hicolor' / 'scalable' / 'apps' / 'spider-diagram.svg',
    'mime-icon': DATA / 'icons' / 'hicolor' / 'scalable' / 'mimetypes' / 'application-x-spider-diagram.svg',
}
MIME_XML = """<?xml version="1.0" encoding="UTF-8"?>
<mime-info xmlns="http://www.freedesktop.org/standards/shared-mime-info">
  <mime-type type="application/x-spider-diagram">
    <comment>Spider diagram</comment>
    <sub-class-of type="application/json"/>
    <icon name="application-x-spider-diagram"/>
    <glob pattern="*.spider" weight="80"/>
  </mime-type>
</mime-info>
"""


def refresh_desktop_caches():
    for cmd in (['update-mime-database', str(DATA / 'mime')], ['update-desktop-database', str(DATA / 'applications')],
                ['kbuildsycoca6'], ['kbuildsycoca5']):
        if shutil.which(cmd[0]):
            subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def install():
    if SYSTEM == 'Windows':
        return windows_install()
    if SYSTEM != 'Linux':
        raise RuntimeError('Installing is for Linux and Windows. On a Mac, just double-click spider-diagram-mac.command.')
    me, prog = Path(__file__).resolve(), INSTALLED['program']
    for p in INSTALLED.values():
        p.parent.mkdir(parents=True, exist_ok=True)
    if me != prog:
        shutil.copyfile(me, prog)
    prog.chmod(0o755)
    icon = unpack(EMBEDDED_ICON) if EMBEDDED_ICON else (HERE / 'icon.svg').read_text(encoding='utf-8')
    INSTALLED['icon'].write_text(icon, encoding='utf-8')
    INSTALLED['mime-icon'].write_text(icon, encoding='utf-8')
    # Some launchers skip an icon folder that has no index.theme; borrow the system one.
    theme = DATA / 'icons' / 'hicolor' / 'index.theme'
    if not theme.exists() and Path('/usr/share/icons/hicolor/index.theme').exists():
        theme.symlink_to('/usr/share/icons/hicolor/index.theme')
    INSTALLED['mime'].write_text(MIME_XML, encoding='utf-8')
    INSTALLED['desktop'].write_text(f"""[Desktop Entry]
Type=Application
Name=Spider Diagram
GenericName=Mind map editor
Comment=Create spider diagrams and export them as pictures or documents
Exec="{prog}" %f
Icon=spider-diagram
Terminal=false
Categories=Office;
MimeType=application/x-spider-diagram;
Keywords=mind map;mindmap;spider;diagram;brainstorm;notes;
StartupNotify=false
""", encoding='utf-8')
    refresh_desktop_caches()
    if shutil.which('xdg-mime'):
        subprocess.run(['xdg-mime', 'default', 'spider-diagram.desktop', 'application/x-spider-diagram'])
    return (f'Installed. Spider Diagram is in your app menu, .spider files open with it, and the program\n'
            f'itself is at {prog}. Remove it again with:  spider-diagram --uninstall')


# ---------- Windows: Start menu shortcut and .spider file type (current user only, no admin needed) ----------

WIN_APP_DIR = Path(os.environ.get('LOCALAPPDATA') or Path.home() / 'AppData' / 'Local') / 'Programs' / 'Spider Diagram'
WIN_SHORTCUT = Path(os.environ.get('APPDATA') or Path.home() / 'AppData' / 'Roaming') / 'Microsoft' / 'Windows' / 'Start Menu' / 'Programs' / 'Spider Diagram.lnk'
WIN_CLASSES = r'Software\Classes'
WIN_KEYS = [r'.spider', r'SpiderDiagram.File\shell\open\command', r'SpiderDiagram.File\shell\open',
            r'SpiderDiagram.File\shell', r'SpiderDiagram.File\DefaultIcon', r'SpiderDiagram.File']   # deepest first


def windows_refresh_icons():
    try:
        import ctypes
        ctypes.windll.shell32.SHChangeNotify(0x08000000, 0, None, None)   # SHCNE_ASSOCCHANGED
    except Exception:
        pass


def windows_install():
    import winreg
    WIN_APP_DIR.mkdir(parents=True, exist_ok=True)
    prog, ico, me = WIN_APP_DIR / 'Spider Diagram.cmd', WIN_APP_DIR / 'spider-diagram.ico', Path(__file__).resolve()
    if me != prog:
        shutil.copyfile(me, prog)
    ico.write_bytes(unpack(EMBEDDED_ICO, text=False) if EMBEDDED_ICO else (HERE / 'icon.ico').read_bytes())
    # Start menu shortcut, starting minimised: the app itself lives in your browser.
    script = ('$s = (New-Object -ComObject WScript.Shell).CreateShortcut($env:SD_LINK); $s.TargetPath = $env:SD_PROG; '
              '$s.IconLocation = $env:SD_ICON; $s.WindowStyle = 7; $s.Description = "Spider Diagram"; $s.Save()')
    WIN_SHORTCUT.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(['powershell', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', script], check=True,
                   env={**os.environ, 'SD_LINK': str(WIN_SHORTCUT), 'SD_PROG': str(prog), 'SD_ICON': str(ico)})
    # .spider files: their own icon, and double-click opens them in Spider Diagram.
    values = {r'.spider': 'SpiderDiagram.File', r'SpiderDiagram.File': 'Spider diagram',
              r'SpiderDiagram.File\DefaultIcon': f'"{ico}"', r'SpiderDiagram.File\shell\open\command': f'"{prog}" "%1"'}
    for key, value in values.items():
        with winreg.CreateKey(winreg.HKEY_CURRENT_USER, WIN_CLASSES + '\\' + key) as k:
            winreg.SetValueEx(k, '', 0, winreg.REG_SZ, value)
    windows_refresh_icons()
    return ('Installed. Spider Diagram is in your Start menu and .spider files open with it.\n'
            f'The program itself is in {WIN_APP_DIR}. Remove it again with:  "{prog}" --uninstall')


def windows_uninstall():
    import winreg
    for key in WIN_KEYS:
        try:
            winreg.DeleteKey(winreg.HKEY_CURRENT_USER, WIN_CLASSES + '\\' + key)
        except OSError:
            pass
    WIN_SHORTCUT.unlink(missing_ok=True)
    (WIN_APP_DIR / 'spider-diagram.ico').unlink(missing_ok=True)
    windows_refresh_icons()
    # The program file may be the one running right now, so it's left for Windows to tidy away.
    print(f'Removed Spider Diagram from your Start menu and file types. You can delete {WIN_APP_DIR} too.\n'
          'Your diagrams and library settings are untouched.')


def uninstall():
    if SYSTEM == 'Windows':
        return windows_uninstall()
    for p in INSTALLED.values():
        p.unlink(missing_ok=True)
    refresh_desktop_caches()
    print('Removed Spider Diagram from your app menu. Your diagrams and library settings are untouched.')


# ---------- installing from the app, and updates ----------

def installed_program():
    return WIN_APP_DIR / 'Spider Diagram.cmd' if SYSTEM == 'Windows' else INSTALLED['program']


def shown_version():
    """The version to show. The source folder counts as a release when it's exactly the last published
    version (checked out at the release commit, with nothing changed since); otherwise it's 'dev'."""
    if EMBEDDED_HTML is not None or VERSION != 'dev':
        return VERSION
    try:
        git = lambda *a: subprocess.run(['git', '-C', str(HERE), *a], capture_output=True, text=True, timeout=5).stdout.strip()
        released = json.loads((HERE / 'dist' / 'version.json').read_text())['version']
        if git('rev-parse', 'HEAD') == git('log', '-1', '--format=%H', '--', 'dist/version.json') and not git('status', '--porcelain'):
            return released
    except Exception:
        pass
    return 'dev'


def about():
    packed = EMBEDDED_HTML is not None   # a built single-file copy (not the source folder)
    return {'version': shown_version(), 'system': SYSTEM, 'updates': bool(UPDATE_URL) and packed,
            'canInstall': packed and SYSTEM in ('Linux', 'Windows'),
            'installed': Path(__file__).resolve() == installed_program()}


def fetch(url, limit=20_000_000):
    with urlopen(Request(url, headers={'User-Agent': 'Spider Diagram/' + VERSION, 'Cache-Control': 'no-cache'}), timeout=20) as r:
        return r.read(limit)


def latest():
    return json.loads(fetch(UPDATE_URL + 'version.json?t=' + str(int(time.time())), 100_000))


def check_update():
    if not about()['updates']:
        return {'available': False}
    info = latest()
    return {'available': str(info.get('version', '')) > VERSION, 'version': info.get('version'), 'current': VERSION,
            'summary': str(info.get('summary', ''))}


RESTART = False


def apply_update():
    """Download the newest build for this computer, check it, and put it in place of this program."""
    global RESTART
    if not about()['updates']:
        raise RuntimeError('Updates are not set up for this copy')
    info = latest()
    name = 'spider-diagram-windows.cmd' if SYSTEM == 'Windows' else 'spider-diagram-linux'   # Mac uses the Linux file
    data = fetch(UPDATE_URL + name + '?v=' + str(info['version']))
    if hashlib.sha256(data).hexdigest() != info['sha256'][name]:
        raise RuntimeError('The download was damaged; nothing was changed. Try again later')
    if b'Spider Diagram launcher.' not in data[:4000]:
        raise RuntimeError("That download doesn't look like Spider Diagram; nothing was changed")
    me = Path(__file__).resolve()
    mode = me.stat().st_mode
    write_atomic(me, data)
    if SYSTEM != 'Windows':
        me.chmod(mode | 0o755)
    RESTART = True
    threading.Thread(target=lambda: (time.sleep(0.5), SERVER.shutdown()), daemon=True).start()
    return {'version': info['version']}


def restart():
    """Start the freshly updated program in place of this one (no new browser tab: the page reloads itself)."""
    me = str(Path(__file__).resolve())
    if SYSTEM == 'Windows':
        si = subprocess.STARTUPINFO()
        si.dwFlags |= subprocess.STARTF_USESHOWWINDOW
        si.wShowWindow = 7   # minimised, like the Start menu shortcut
        subprocess.Popen([sys.executable, '-x', me, '--no-browser'], creationflags=subprocess.CREATE_NEW_CONSOLE, startupinfo=si)
    else:
        os.execv(sys.executable, [sys.executable, me, '--no-browser'])


SERVER = None


def main():
    global SERVER
    setup_log()
    args = sys.argv[1:]
    browser = '--no-browser' not in args
    args = [a for a in args if a != '--no-browser']
    if args and args[0] in ('-h', '--help'):
        return print(__doc__)
    if args and args[0] == '--install':
        try:
            return print(install())
        except RuntimeError as e:
            sys.exit(str(e))
    if args and args[0] == '--uninstall':
        return uninstall()
    url = f'http://127.0.0.1:{PORT}/'
    if args:
        url += '#open=' + quote(str(Path(args[0]).expanduser().resolve()))
    for attempt in range(1 if browser else 40):   # after an update, the old copy may still be letting go of the port
        try:
            server = SERVER = ThreadingHTTPServer(('127.0.0.1', PORT), Handler)
            break
        except OSError:
            time.sleep(0.25)
    else:
        # Already running (e.g. another window): just open another tab on it.
        if browser:
            webbrowser.open(url)
        return

    def watchdog():
        # Stops a few seconds after the last tab closes (a reload is back well within that). A tab from
        # an older version, without the connection, just checks in now and then: then it's IDLE_EXIT.
        global last_seen
        before = time.time()
        while True:
            time.sleep(1)
            now = time.time()
            if now - before > 20:   # the computer was asleep: give the tabs a chance to reconnect
                last_seen = now
            before = now
            if live:
                continue
            if (closed_at is not None and now - closed_at > 3 and last_seen < closed_at) or now - last_seen > IDLE_EXIT:
                server.shutdown()
                return

    threading.Thread(target=watchdog, daemon=True).start()
    LOG.info('started %s on %s %s, Python %s', VERSION, SYSTEM, platform.release(), platform.python_version())
    print(f'Spider Diagram is running at {url}\nYou can minimise this window. It stops by itself a few seconds '
          'after you close the browser tab.')
    if browser:
        def open_tab():
            # A tab left open from last time reconnects by itself within a second or two: then use that
            # one rather than opening another. (Opening a file always gets a tab to open it in.)
            if not args:
                for _ in range(30):
                    time.sleep(0.1)
                    if live:
                        return
            webbrowser.open(url)
        threading.Thread(target=open_tab, daemon=True).start()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    server.server_close()
    if RESTART:
        restart()


if __name__ == '__main__':
    main()
