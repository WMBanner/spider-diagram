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
    'g3CtKlezgRzYgZiyuFfrzSYQaks39K4BS04aAPCROiy/LtjSqtrsGW8cAF9OlFOT7N4pImdGvkQBdfBGMryMNqN1sgybRWPKTFBr'
    'aXUYEMxKD3h3U2/JaxOmqg6cHPhJW2u1tV5vGY0v8sA5k5EAD2APcCwVDFzaZOEyd1N79L5vhna7WW307hrN7e1vF/c/vpyPtne2'
    'v23DL/jc3ms0R4ffL65O9m61nYtL9ceXy/0ruLcPDxx+3qZ/vj1tb+9Efe98fnVv7X4+GP+4cbYPoT14f589sr0z/m6cPG2v8g/0'
    '3Yu+0yf0f3n0bfsX/OPe/7g9ucNvXfyzez6/OXBNBOyAwDv3xO+v7Lcjfp+x34Z1uKPityv2e3598GUPv/2g9sZe5reT+X03OPxC'
    '7xMQe89R//D6LoGP8HT846Z1fUVYGuGfwfbh8fbVaOdwe//L95trfySe7rcB9Xt3GrZ0z/At8OxMAF9R8wp7MnEMn8Wt3Qt8/2wM'
    'f6Kwl2ovhe/bnfFgsp9MBrz5YwL3z7568P3kBi7t9/DytJ/Av7N4PLvbbDz7g+3+087j9if43N5x8frFt53Z9qfj7aMRDHrv8/bx'
    '9vbz9l6/oT/tAP6u9naQ2J6u9uHzYOfb1aedp6fPO0+Dw52n7tHu0/3x/rfuxf54/2z/fP/yYPx0u//8zTw43z//tLv//dNYtQ6f'
    'u8P954HzZfez/WXnyT587rC2v11BewNor/l5d7tpH+zsXx2Om/bP/d9pwHDPd7f3nrZvRnvbF4D9MYD+vL/T6H7b/vREawv6hmup'
    'f473d759P9weHTaet7c39nHtPH2DZ78BfFeft8XKOT8Yb4+O9/dHV58+Xx6cD64OdkcmEOb5sXOsf5nf9/evvux9uRiNBjef1ZP9'
    '+9nh85Vx9oR9AxHhejxga1f+Z38X+jrYGQ0+43MnY7g/2gcYvwGOj/fjvnfg/RHBeQF971zdHDyPfnwa7zxD38HhefPibKe78+3m'
    'WP1yGT4eNvQRTOXTPo5/b//bdmP7dKp9mp6PnttfX16m+73zh6vvx5/2L+ni0/fzsyvT/bS3M/7Pfefb1ff948/Th5OLSbh3szt2'
    'L760766mwbY2Ov7s8cvbT47ta1/Np5Pve7v/898fwe29L+fn/t63K8DIxTza10cnO5dX5nj8n+Jbw/z69aF9P51Ob6bXnfvzw6v5'
    'xtlTMOsPLzTzwnxwOw9Xp7Nm5y7s7/im9s3RNibRVef69Eyf6PPnk907Y/D8aPxoXT2rVviiDm8ubfPcP2lc/TAeXf9uumHcDDSn'
    'u+Pd3l88zCaTuQeK83B+PPem1s1GNPnsPPeHTe9iuzuZP5pngdue6u2mf/fgTL40nnZfTrWw89W0+uPrq5dr4+Ws87ll99SX+yu/'
    'F3yOtKeHo8vuy3XLO2zdfH7cOPvxML3c+HGqnb2cds/m0N/MNc321cP09vH8qvNyrBr6pD39HtxtPDhH7tnlk/Gj++Vu3D64O9LP'
    'nzruWfv45fzMOwyee5cvEUybdfByu/vl/PL6/rt19t3rX/e7X76pp9POkT+bfZ+Eze5t1wzG6vPZ6Zf29G7j/MuTPZxqje3ZRufx'
    '3LhULw2B8Enzx8ifqDv+V/Pu6viz/G17+rD7af+KrfJvQCX/+PUKEzo2H4ASzrXrm/O9znf97DIaHz1+nl49WG508thv721rt1df'
    'rbOnzuz6eu47PzobD2ef7J37pn1yej30w+dG9PWk93xzeD7+Hp1E+5eWrUfDg8uv22fu7dG8M/sxDB6NqXV9Nftx9uPoYAKT7xj9'
    '8fkhMMnneRulqLvhhzvHw88Xvf7UNKzerj2+fNjbbzlPbuMuiI5OH76E3mSsnT7r0XX7+sGdTRs7t8dX2rl+qW7sd4fdbVXdmDUP'
    'Tvtj7dujM20+G8+9lzuLRjq83Dv7clXMnXbGByf00NVx8B/AHy8t60idRvfXtvtw1bjSjj5p7cHDhfd5ph61taOG29AH0+j58vrW'
    'Pz0/ODs5PxsfXF2e+X3vR/s7CAjtuPeo3huj7bPJU++GS56H868P1+d26+r74fP99bT/3HHNjeDiwZ2/nF8PZlfq1aA1+Xz3+LXv'
    'Xl2pLzCto6ZBIB1q6svzlyKADz5tf2cs7fvJzjfO0vA3PGVuqwefRifwwAk+AD93xv/Q+7v6gXV7ODePHv1z25ifuXD9ZgB0Nu+f'
    'XE9ae9MH57s380a3R9fzB+32wDrufne9K/XBvf56/TnwH83RyfXz6Xf365c74/rH2fVt85N2Njm7jfYf2yeu9r2nnx5uhL39Z60x'
    'fLjvmWrnLGppk6Po8Gx693C/va0+o7K3rRmnRu/YOjr52rgJOo3t3WPjy6P6vTc121r3vvfVO/txMJ817IfZda+90ezt6ju6Nfsx'
    '+3E5Mb43LqN5s2P6raNZ66V1eNy5MKeXd/qX5/aXjdNAvetOTpF7nGybe4breV+/RNvm7t23TyPOVuAGSKL+N7gGn3iD5JQP6m5f'
    '/BAciIkqbIALsP/YJ3YmzclwEH12D54PAr/X/nSCD2kbU/PWMb0fvRf36vz6sv1sXL6M5oPbo8fvrt348XA1aUc/7LNBJ3A+P46v'
    '9QP1+uAc/j+1tZH5ZNs/bsPH54e29/3x5fLw+vj8eqP3Re0Fpt653J3dNCf2/HpDnTSCmd7et2ezifdy9dS9u+9buyfmudl+PJx9'
    '0xDyvWO1oZvt4Z32fHuvvQxuz7uh/XWwMf0+tx7CSetTx5w6nuZt2NuPxpHbfrSbDw+PbaBRGmxvL9QDy3GOrNnk8/TO3R98HrUm'
    's4eH1vUJcsUYQ7vNOZfUNzuBIHccCi0C+LZz7/tP3/E/nNQd525n9PSf/3Pbf9rbpbn+evzp66frzx7R5dN3Fzjg90/hAeOF/5N/'
    '2zkffWPL7gFJ+9Pt/gUyrhtiXF9gJq8Z45rA/F4T48L7+4OX++O9vWFvOu+cTK9616aqN44eT87c3m330uwcfb0Nx8OZeuw9fn/u'
    '68O7m7Pu9pfbffvscL570oWeTo/ndhSOrxtW95N23uh8dR8a53e3rcPr4bFhzye9fjjtzXXveaBZL+blrr9x88Ob3XX8/rT9Cd4/'
    'Oz7yTrqPt42D+ek3r2nqjW/PncnQuz2LgHsFjQPr4bY5+XIdXf+4a/UHG4M96+waibT1dXZ9/3B3dH/rNoKrq9bp5UWgtg60g+5V'
    'cBU1nnY0tdHdPmg3RtCTij19bZ9etr7ebezdH0/Pvvauuy9fwt637ovZGL90nMbd+ddH7dtM7V/ffNkwne/dx6cTtXcEWDrc1k/D'
    '02u/377wDmfTXnv8qF7p9hctMq/v591PD97zQ3T9+XF225pYpj5+6nu75vTu8a5z3J9qyHW00y/a2ZP+bX50H/x4uFVvzetLo2c8'
    'njz/mN0E2u7t0cncaX17DK6uPz/YTd31voZG05rNvnSmuyRQcPoOWtn5Wza/P3kfrn3aH+IAAsHLL+nHzsPp9/a4Gdx9dSMjMFS3'
    'dbqhmRvRlee190HePP44mL1cPt5+dQ/N/f4X//j2rLW38/T1JHz8Et3MntXpTdCeb1xYbW9v8KwN55++P6jfvY5nbrQDLegMzzt7'
    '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'
    'qiqXuirg3wyPiXIJI7rylhoO5ma+5XWcq6zqF+MI+slz4roKNc5nOYKO5eN1sVjaclUtBF31hGfslZeXHm22yhAYarfQz7CG2Ovn'
    '/GOKFvUJ1lvBTQCH4zLwMRi0Tqe5gdq2W0/3uXUxVTj2ikFKkZZGlDsH64fWofAm33xebjuT+iNZVUBcQRdJopcWJLCkj12YwzWq'
    '/fhPQFNZOqItv9Gxu9wrOfi5tshfWAveqQ3tqumP0bIuhrYHG/b5jvQ4enk3efnu/Es9+9L7a11Ox+N30kf0T4T2a5msRnU9aWZ9'
    '1XVcA0avjwOk7bVjmDuZUX3JN9rJHUcaT1NbuKKTeLH86JtLaU06t4cHPBWbeOPPPGmSd2Qj9je+2W4dHOQx7Ylfo50g23nuKt1h'
    'f07sMPgy/dfRCocLxIXkHCKbq8dQ5xBoKkQb2lhNHqJ1kirqhC89E2+UG+nK26PkwYgP9g5SQKAtZH20ms+WDZAppeM/U1q6sf3W'
    'WI38PZLLwKBof68U3ufzhr5dbezYVR7MMLFL+m6D53IyG3lN8cq4sbcWwi1/hK6DH7hRCg/OAH8nl/9Kr3B5uFL38J17OQ490paj'
    '4/VHypxz2dhUkW5xJf7If//VtbDeew7onWl+/ywEdrAiuCr5T4XGE6Z4Xt4ixJI7Wf1WnUUcUK0pyQZhy1syoFMR0WGoU1bBBWtE'
    '2hDP4i4ZN03WNmL1zZXhDNLN0puk14iJI3DZd89ZRc1qNS8WheNnYlApt1wNcEGxsU7qEEIcCnkbtdjb32Y73+aRB7SX8VnLS/2z'
    'A3ZZ/uX7x/wTuz3jg6TjuQLH0L/tJBibvDuqY0UiP4zIOzlz78a1m8mDXJMn7aq9YKN8PwqVsihO9hOGCucFHKb0WO2Sctj6yFzn'
    'UxK3suvsYVEvyvW2w/Fa5lDl7e6Gt5KPTAqeZJGLtT0p/TDcRZ7h6wN1F7Ym3Fa8onxY9R2kYRW8Ik7/8bsXj87gFdG3c/bxPz4W'
    'CfIfi8n8BJ5u3/FqvOTFC15c6sUjXiC1xcnj7O60f5Z7hfDiEgoZBum88DIRoiGJqfXTdAk/TvsuuBAKLfamstNP2QsZxsNmxh9H'
    '2T9m3YMDXPHH2UkCGDQpb1FXE+yBgkvFWwrGCekLSkgrPbuycrLPIPZ4HbWeUsVpeUYtE/7uZrikrim2UJyjlm8+XzTa+V0Tfzv2'
    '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'
    'Fn4W0Ms6wMsiAcnEquGZrPviB5nQ5rht2yE2pp5xml3ebnvvtbGGHpJZZTkhq9VZlOUfGyyqJh/sbt1LBQhTQCfIkcC8cckJ0Gpo'
    'J8vP/nSxvtozuNa/V//EioWMqiYZnJTY9a/79lC23qtJUz92OviXr/afv91/8sc33NPq6NU7zTYeK8CT+MMWVEMGtaT3pZSg38ZW'
    '1ryY4NbeMS4tEFIhd5PRFXApPzIV6Dev9R/+VzMm888X/O/zH/jPT/rWlXnxp+f889nz7/XRT/b5T1onJol/IKEu//jxNf+VVr97'
    'sMMA7nJnbPPVd5/rP1/g+ed4/qX/6yv310/a0Cv953vtXMhYw59PtN8/aP+/e20NMu8IHzG7nf6FvN/6F3J/61+vrZD+owWfvfiz'
    'dAG80psfn7xkRo1vX73cxx+feArx7PWrH91Sbf7S1Gvmmkt8PTyZC+G61v9OiQu55jVwvRA+FF6/15Op++Ld6bVcOWfX4DauCc25'
    'RoCbaxifrxHC9BrCwTW5kGvlVK6VQ7kG4y9XTO/6ndyK0+vexWA4vZZL8F2vaAlJipEM1SzrMZ5h3r9Tynb45zMgPyp47DK444eS'
    'vdsSt5uhiem5liG6B8N3cVSQyx4N9E3csR4mqDjYSDgFCh/yKUrV5tlipkBNnLIq77o00BEeSlgrtZGUOgk/LHwTqipnY7/Y3to6'
    'JvaZRDCkQvBJFao9WZryy28xvVsmUebGVjWZrkvWytQYUVG5hn6SIdk11M7mF0Q/e1JzIOW6cZaPeyiBycDcW2I6mfhkMEqbLiYK'
    'tpKFUMozA9vXOzUCBNgYtkFUN7vnkl1XUlXO8xOXC682xbVdroYpTxOL3ZNDiOhMxd6OnKfhaDHd8YhgxiK8ZUSl3BdJZ5EDm8iD'
    'zV8Y64cG7sNNJOy4RsC769PhyfVlfjxr7eLAfvVF+6C38RdhD9Y3Hx0W3XXPHtSMjFmybWDLFpXM35IDg/MITzquKjpb8LRC6uCz'
    'HSxIyookOV3SFUFK56I68+rqWbsmLoHcbvXTeU611WQKXZ6wnZMpvY/nCr5eOtOtak2YpNo+pDnGk6qYRh6rVvOZ4w1aEXOSj9or'
    'i9Y2sq+JU8Pv71J/pJ5qzVzeYuTknV7yz251/8ObgkT3xaRuq/RaHg0YevKOWUbp/vBQ3m5VJ6/Xzt5VUruU6Jw5/uL/oiPin944'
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
VERSION = '2026.12.07.1424'        # build.py stamps each build with its date and time, e.g. 2026.10.19.1534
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


def memory_gb():
    """The computer's memory in GB, rounded (browsers only say this roughly, and only Chrome-like ones), or None."""
    try:
        if SYSTEM == 'Linux':
            kb = next(int(l.split()[1]) for l in open('/proc/meminfo') if l.startswith('MemTotal:'))
            total = kb * 1024
        elif SYSTEM == 'Darwin':
            total = int(subprocess.run(['sysctl', '-n', 'hw.memsize'], capture_output=True, text=True, timeout=5).stdout)
        elif SYSTEM == 'Windows':
            import ctypes

            class Status(ctypes.Structure):
                _fields_ = [('dwLength', ctypes.c_ulong), ('dwMemoryLoad', ctypes.c_ulong), ('ullTotalPhys', ctypes.c_ulonglong),
                            ('ullAvailPhys', ctypes.c_ulonglong), ('ullTotalPageFile', ctypes.c_ulonglong),
                            ('ullAvailPageFile', ctypes.c_ulonglong), ('ullTotalVirtual', ctypes.c_ulonglong),
                            ('ullAvailVirtual', ctypes.c_ulonglong), ('ullAvailExtendedVirtual', ctypes.c_ulonglong)]
            st = Status(); st.dwLength = ctypes.sizeof(Status)
            ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(st))
            total = st.ullTotalPhys
        else:
            return None
        # Some is kept back for graphics and the system (a 16 GB laptop says 15.4): round up to a usual size.
        gb = total / 2 ** 30
        return next((n for n in (1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256) if gb <= n), round(gb)) if total else None
    except Exception:
        return None


def os_version():
    """Which version of the operating system, e.g. 'Ubuntu 24.04', 'macOS 15.2' or 'Windows 11 24H2' (browsers hide
    most of this: every Mac says 10.15, Windows 10 and 11 look the same, and Linux is just Linux), or None."""
    try:
        if SYSTEM == 'Linux':
            info = {}
            for f in ('/etc/os-release', '/usr/lib/os-release'):
                try:
                    for line in open(f, encoding='utf-8'):
                        k, _, v = line.strip().partition('=')
                        info[k] = v.strip('"\'')
                    break
                except OSError:
                    pass
            name = info.get('NAME') or 'Linux'
            return f"{name} {info['VERSION_ID']}" if info.get('VERSION_ID') else name   # rolling ones (Arch) have no version
        if SYSTEM == 'Darwin':
            # (Python built for older Macs is told 10.16 on newer ones; sw_vers always says the real one)
            v = subprocess.run(['sw_vers', '-productVersion'], capture_output=True, text=True, timeout=5).stdout.strip() or platform.mac_ver()[0]
            return 'macOS ' + v if v else None
        if SYSTEM == 'Windows':
            build = int(platform.version().split('.')[2])
            name = 'Windows 11' if build >= 22000 else 'Windows 10' if build >= 10240 else 'Windows ' + platform.release()
            try:
                import winreg
                with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r'SOFTWARE\Microsoft\Windows NT\CurrentVersion') as k:
                    return f'{name} {winreg.QueryValueEx(k, "DisplayVersion")[0]}'
            except Exception:   # older Windows 10 has no DisplayVersion
                return f'{name} (build {build})'
    except Exception:
        pass
    return None


def about():
    packed = EMBEDDED_HTML is not None   # a built single-file copy (not the source folder)
    return {'version': shown_version(), 'system': SYSTEM, 'osVersion': os_version(), 'memory': memory_gb(), 'updates': bool(UPDATE_URL) and packed,
            'canInstall': packed and SYSTEM in ('Linux', 'Windows'),
            'installed': Path(__file__).resolve() == installed_program()}


def fetch(url, limit=20_000_000):
    with urlopen(Request(url, headers={'User-Agent': 'Spider Diagram/' + VERSION, 'Cache-Control': 'no-cache'}), timeout=20) as r:
        return r.read(limit)


def latest():
    return json.loads(fetch(UPDATE_URL + 'version.json?t=' + str(int(time.time())), 100_000))


def is_hotfix(info):
    """A hotfix (release.py --hotfix) only fixes things in the last full release, so copies on that release or a
    later hotfix take it quietly. Older copies get the usual notice: they'd be getting new features too."""
    base = str(info.get('base') or info.get('version', ''))
    return base != str(info.get('version', '')) and base <= VERSION < str(info.get('version', ''))


HOTFIXED, HOTFIX_LOCK = None, threading.Lock()


def quiet_update():
    """Put a hotfix in place, if there is one: it takes over the next time the app starts. True if it's done."""
    global HOTFIXED
    with HOTFIX_LOCK:
        if HOTFIXED:
            return True
        info = latest()
        if not is_hotfix(info):
            return False
        install_build(info)
        HOTFIXED = info['version']
        LOG.info('hotfix %s downloaded; it starts next time', HOTFIXED)
        return True


def check_update():
    if not about()['updates']:
        return {'available': False}
    info = latest()
    if HOTFIXED == info.get('version'):
        return {'available': False}
    if is_hotfix(info):
        try:
            if quiet_update():
                return {'available': False}
        except Exception:
            LOG.exception("couldn't put hotfix %s in place quietly", info.get('version'))   # then it's offered as usual
    return {'available': str(info.get('version', '')) > VERSION, 'version': info.get('version'), 'current': VERSION,
            'summary': str(info.get('summary', ''))}


RESTART = False


def install_build(info):
    """Download the build for this computer named in info (from version.json), check it, and put it in place of this program."""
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


def apply_update():
    """Download the newest build for this computer, check it, put it in place of this program, and restart."""
    global RESTART
    if not about()['updates']:
        raise RuntimeError('Updates are not set up for this copy')
    info = latest()
    install_build(info)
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

    def hotfix():
        time.sleep(10)   # out of the way of starting up
        try:
            if about()['updates']:
                quiet_update()
        except Exception as e:   # offline, most likely: try again next time
            LOG.info("couldn't check for a hotfix: %s", e)
    threading.Thread(target=hotfix, daemon=True).start()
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
