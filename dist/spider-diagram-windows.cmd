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
    'eNrUvdly40qSKPh+vgLNY3VTKnHBwlWZqb5aU5mpLbVnVtcDSIAkJBCgAFASVbfN7lPbNZuXmZ4xmz+Y13mc95k/qS8Zd48IILCR'
    'lDJPdd+ziCSWCA8PD9/C3ePDP1n+IJpPbWUcTdyt3z7gh+Ka3uhjxfYqeME2LfiY2JGpDMZmENrRx8osGta6FXHZMyf2x8qjYz9N'
    '/SCqKAPfi2wPHntyrGj80bIfnYFdox9VxfGcyDHdWjgwXfujho1ETuTaWxdTx7IDZc8xR4E5+dBgV3/78E+1mnJp9hUHmt2kv/Xw'
    'cVRVorGthNCzYgbRkx/cK2ZI18zplD2l1Grwuut490pgux8reLGi4GDh+8Qc2Q1oZ+N54laUcWAPP1YsMzI3U3eqfzJ24asCX73w'
    '4590fRxF081G4+npqf5k1P1g1NBVVcXH4aaCKNjxn/FBVVGVdhP+g+9/MvahHcsehuwbgGSbwafAtBxAk+JY+ELkuDa28azR6/h1'
    'nnx91pOr9FWL2w0jf6r4wyFOjHgGr9UGvusHeOlPutEcdK3hEL43Cl/SCl/SW23D7icvNdKA84vJuAJ7ECk0ep0Ajb8xOoBvbYJu'
    'bDujcZT8DugdDVGlDB3XxV+zwF0DEBAr6wkEIyUKTC8c+sGEcIY/XDOy1zRd0fR6a10hslrT6u12u7MuN+j5ns1GGfj3Nh/hkHDC'
    'r9ViMPW6Jl3GUQ/MKd4I/JlnZW7d+Y4n32OQDpxg4NrKgA2NsDCYJ98JxUYysNLHjXorfh5GVfIGm3X2Rm+F57UOa5aD1Fupk/Yb'
    '3mkuhWtqRmOFVsAxTGLvulXXjrVmvatoar3nGvVOTasbx5qBV5r1pqvDF/hxDLd1dqUmLvXwCryltOotpSd30hjxT1yoxn6FsZWQ'
    'OE5t7IcRsYpwEDjTaOs3RWk0lO3p1J0TQ4H/gcv0baA6G8gpCCNlajpetAlsZWJP+nZgW8AafWByVcV2Q5uxpnkY2RMFFljkeKM6'
    'NBoFc+VvCvDb2QRWT1182Xdt9hu4DzxdZ919VFwfSPki8gPgR/WRHX2G5tbecZgtxiU36eF369C6ovy3/6asTcxoMD624fbau7Up'
    'cDU7CNmaBoaLz24qlhncr79br9Ojdqj8s/IOL71TNpV3Li7Md+vvlX+FFgf4wGsg5q/j2x8aApkfwmiOfFxRNgPfj5S/Eay1Wn+0'
    'qfw+bA4Ne/gefk5Nz3bxCv2DV4Bvw29tCHyoi78ns8i24Eq739G76nveDK5AuGgbtmaZ+Jg5GNg4N78z7oWXxv6jHWDb2lC1B3gl'
    '8J90vNAfmsOuaCqMANPiagcfs3xsyOpZ7QG95nsMbLtrcyDhCoeg3xsM2FtwjcNuNW0rbh4mBSYzNUR2KTfSyDfDKH+FP8df562O'
    'GSGO+uaa3mpVxf/13jrhzPZmtXBsWv7TJggkTZ0+Kwb+oRfUKv5b11rrojWfAGl1VcOikdzz8XaGbYY4uMLH2xtavb7OXkwTGFEB'
    '3vhXMel/QUqpEZmglA3uK39N04GmacD/ZTrQTG2gqwkd2E27ZfdkOujpva5pZOhAtw3N6KbogIk+mQ70lt7VbYkOtLbW1fpZOtCa'
    'WkvrJnSg96H1lkwHmqWbzWaaDoxmS+0MU3QAlKEmMxbTAUxuWx/k6CAZqaCDzBVBLwxnBXTQrurdqqEDEeirU0ErQwVN07K7qkwF'
    'GqBNs9JUoA/b/WariApwmgUR/Bm4SN9/roXOC/DCTfgeIBODS4zT/GXsWJbt/RWZjRNOXXO+qaC8Vv7JmaBKaXoRe7DuDOAZktOb'
    'itaewvtMmRC/hq79zN59T5JffGfyelMZzIIAyGIXQX2fkvubiv4+I/EBnyjT32elfXwdyClygEvXTKB5uFwzpnxE/VkU+Z48HsfD'
    '12sI4HuFnq85wNFDgAkAsgGau1kYOcN5javPyY0RgtLKNA2oqAOqHyV8NFP4oF8TMxghwCrBhh+6aAc1/SpMhYVSKX5OakBV//Re'
    'wSUzdJFw2ByxK8Dcfdet9e2x+eggMTMsE3jUIBFE3xzcjwhVm8qjGazhYgeCJDoRV4CW1wt6ofeHvscH0tDqTaUGmr1r15hgrSo7'
    'qNkfm4ML+n0Az1aVyoU98m3l6nOlqpz7fT/y4dqh7T7aOE/KiT2z4c52AAZIFYwHL6yFduDwpRlPFZsj/AtyFpVaBy0PAHs28QRJ'
    'o1kE1srfCgZJLAwGFVM5zNcExgH4D33XsfhjSA5c0taBD8m0IgHwFODk498SqiHiABQpNN9T07JoiQG50EKXOtgQ/XDAQN0vhSo/'
    'KmSVHFw+9rEGbeEc4bqGtaW10hTXJYIjeqOnnjhhdVSgsqcxjAM0MHNgI/WwAWLjv4OWgQZl6dqZOJ5YsWqGmEg0rL9PAaWngWoS'
    'UG128Tle+iqhqhAoYBkhdhHZz1E8qWgCzUK+KmOk62Ia5IGUMbfMcOveBJ7ILzfstpZctl3XmYZOmMVDui0LFa0UM+Qw1lx7GG1y'
    'IIHmG38mZXXmheajbdXAwPdGoBPi+yAG5yGYtKHTB3V+7D/ZAARopd6IXqGO/tyQut0k+Qr9FizwPD3Rw5ygHG86i+rAmNm8s3Xv'
    'eGNYm1HBbKYnrXBuU1NCV9jE5Qme6QnrxTNbvriLmNgsYlIxmd06vjzNTEVmmZevakMaSS1gi6edDFlc0pLhSZdKeQ2BtOmiIjEY'
    'O66VMAT+MqemOq2DIAZe45dBO8rOcem6S637Nq57IufYiN9UZtOpHQzAjHivuGAqARTYLU1dXW3ak+xg9bQYBC5uu+h2+JskMWLK'
    'WYkQ0+y6DHdMoKVJpJOiNKS+Hl4RDGMKqgJNZiFbkXGFE83lChsWW0qbnh+tbQK5mLACrfVCYSMvI/6ueEHgJr6A/AWRGwHt1ZsJ'
    'oJY9NGduJDdSJ+Ul3x1pvsliSSGY68DZxcHU4BSI9WngwLTOC7uIFyRv5Xcyloo6jJ/Mk1m+r5g7yT0KE01+Ht2EqBEl7NVQcxPd'
    'iSUrKtd15KrwDqdRcxb5SM5DaTHRY54ZMAksOFg7ltC/08iO4ankNmtH6sUJI+nlDFjEGYhv6Bng8LWtRCXN6ZmkaAC7D6JkFajp'
    'pZISIkT5XLtIkXG9JbFnpj+WgFE4G3mKlt6s3/djPZVLMYaf1ThRDo5xEDM+NtrlSpGQNEgAcaO/o/GWnje9m1K86pHvuyHrnfQ5'
    'eHLqhw5TKwPbNSPn0ZbJYM+PFps5WVmFmBZj0TPAJ/ztWTIC8V8c5hKtT+CTYAufmMuoCrKBvtYyeusocMAqwr81EGdT9MzWmNoc'
    '4kCnthmtaWpV0QHGddmuyZEkp0ZZjKdoMwWPAGfTi8ZMpq15G4a2ntALzWo7o/R49gwEkQvDMRXXiSIX9w6gW2UY+BN6IjAdrw9D'
    'ZGpO6QqNoZQUbo6g0B5koOhmH6F9jowmrbGVVEjaib6jpilRNDgkN9vqakZXUimKQaQW+Y/6BJCSYKAd67v1AUyiPyEWPQteZ/oS'
    'HO0sP9E5FrLyNMY3mrRoZRhC714sw7PLRjOKYV+VOaUHTEqsxARUednqaV6tvi9gPenVLHUNq8IZ1EZ822UtQNE+B0PAf6oC4U5s'
    'IOCHmQm2vDuD77h/5UXwMyByyWEPBGX/3onQmrZNUMQGscaav1I2zM1N0Qp3+jA6QeY2JczJI31dI9WyZyf+S+rBQvadwmGs7Kgp'
    'cpbmSE/NkZ71IOXn65ezXAkurnPl3tHjdxI9KrMYieUyTgu8E7pHZ1aKR2VJX5P4C9OwCvhPsV7lmn3bRd/T4P41bKaVUxdWV5aT'
    'bsOJ6bor2x9MTKA/lxsIRXI3Nm/SFnXeFBewwkrkzuJklaY1U+pyPfcM7S1D1zAJppssaPYO2NzrSB9VtscJkgg3hzWUlNl22BCR'
    'XhnRctuBjbQO0+8B1SKSJID7cElGSN0K/OmUPRdbrshILTMc2znrmD9SY3vGm0qtnWiupvdohpLCQopf2o0YU0nf9Qf3YAb6M+AX'
    'JnetsdUmuMEsRCuQmS78VsEl8TRraQBUASCmPCscrrrnW7aEjJjSYu3ND3LUYfZhPQNVvQc6YdhmDZf4Z7j/l9O7ZCvmeUOZv4Hp'
    'DmkfQokXlcGctbOSTYQc52kjoTTLtn1o1QzNiePOJds5tQ6ngV1jK1EggDsmTW/+BC8AZl6gZwsXkh6TI+5JhAtQy7R4jet23EtK'
    'v4Qbo8PEJpuxmv0ImAvFVMR6HPqjoWVh4DihAn9JfcNWmPKmLHWuJirISqwlNcY6vOKa0xCWDTHfYk8fQ0dshmVHldEluW5TwNQK'
    '4StQVRwiM6lrDlvpo6/TntJ+NkM2iu/7VuzGA7FB0kaZOSDCPZ8oCrQU8bXQS0NA02YXtEMTPXSeyaPhKxM7DE10UoZjUM35VI/9'
    'iT1FNg+2lpjxhOToZWQ6U6GwMtIjIS45o5J4khrcqiq1Ltkpsh4Rk3lLTXmQgQENwLZRH5+UmmIw+6aUNeQmgIaaXdDxZt961vJu'
    'FtiA3SLxSt3RqDgm+FCUuh5Wk5Hjz5JlxukcZuAyt9SqfNXyheYPaSqeAEEwMWvAVfkVHqwAjwMvtVh4hOdHdrgOmqtnKQ7QJhrH'
    '3M6CTm6yVjKfQcEXClhGPDG4RcutPFLjZfKoKoB0fi2C9YYbQUmvO5H3GoUm72hW37JaGYcoV2WFtcsAZLZJVfz8iwlDqNnPsLIt'
    '2/pYiYKZjZvrjPYse+AHJsMgDRxXMqfL+Hcs0mNrSOCi/oiRJmljkkHLib4jq8+dMseE1GTdCWue/ZTV35Y48jIvF4HF1YoF3kS5'
    'obEZ1mZTCxZ6FhL/fikU0suvgoSaNj3QAdmEwLtnM4wW0urtULHN0AYKroECADJ4iFGSXG7813t7PoTlAxwvfuVviNmUOxepXuJk'
    'LAyu3sGBs1YmGBSkxDFBYBzOBrYFLFmow/gbXSaLxykNgIu2GDncNUJcVhgdbIUK5vgnZUNhLFV4Vruq2IkTZARK+FoL/aLVhKeO'
    'gafik+uprWLWBy1FyceHoOIG5WtWsuS3iV/fSgcb6N2UqdjNLe0UoSXN9AtoI7dnmn6Fi+nlaki94OVYvSjwlBa8nHJqJ2jA6byI'
    'zGgWZhxTRilLy7xGEMVrbLWt9SK2SsEqmr7IucOjUdaLRWLRQiyNQ1gwiH4hq1j0gpgJRndgvQzTrvZ44lx/9EocSbtr8sSkWjQx'
    'NsV9Lfbz7Yyb6fiQAo8/iZHY4CNelGqCvoCd8HrxunQRaJlFkO7OnsT0i1GIyLOCielmmih2dRRvYi3dEhPElw7HUJU8mNM0XguH'
    'msFsk2MWdJvKhfloK3zD/p8rCo137s9AtcUbptC6uHpDV/fcUZFW5Xgk/2Xtttl9n3Xrw/eBnZ0pGR2ycWm0xOIQHS8JgwhsDPQK'
    '/yMgTLpeHca6RYBy4YAyq9lNy6zYDlhPy7eUUOOGQlamsZ0je1rzp2hAv559CrJqJyE46TbJmZZvWZKGqYUps62YpnvImbXXu92L'
    'N8lXlzKZUWyCorLGnMTkk+Q75Yv2i9POdXQpT5xnaEMJgUKq6aeV7p+qKbduDgrh+Je3UIw8yos0gQIRJOMhiSWSSQ9b9Gy2Q1Gi'
    'D/xuB8GRP9rxYT5mE77V/hMo5+3RIBNS1pj2lqXeAvZcvpGyMKSimwvKWsERlaZ9VWK6HIkF85DyXOa2wsqUrjwPMMp5wGvWcDet'
    'AuEWl056UFvY9K8KTHrlrhhXthIHIqeHJIp4XULAWC9XDzoyeeQmKm5iFUFYuCzo7eLgyWU7m/GbGA/1lA1y+j2aRTnHZcYH0U75'
    'INopH0RTjWmqqeZMnBVEwCsCUtlQe2mSIXW++5+LZFJTWKg4skhy2VyVPGxtROR6lV0T75ClSFYrzZhwKauyE1lNTZQqhagwfiW3'
    '12w/jnPWR7Mk0IUQz5ye1P9lwU4+v50dUwZ+9IKtSdtPbVUrGBYDt9x0TtEVMozY+q9DM6+xile1PYs9JUlvibO7LJAj7wkrl/vY'
    'bN9EsRejr8DnpC8WOPkdnFTbToF0SG9lLfAxyZ5WmialrrfChKUIAilhl72YOyE0JkY1vnEbKa2j5TCyVOfp5XWeQqcFDuos8Ecs'
    'UtGeTKN5YdRNweIp1zV4m3mLW94bmEWHoMUUxdYUBKkt8wsU4OP3Yatnq33gn4tRYdRTyLi0n6OsyyT/BMNUiZUhWklJRRHXnHpi'
    '5hY9ko701tXca66ToE2wRSP3VD1ypmVeqFhEJhs9ZX4ldXH0dVqeMGjioPwih/LixV0aPEAryjMfE46UUyjkQEpZ9YY3T3DOiqNo'
    'W4kpA2ughtvQT6gliFSYOttm8EYMBH84XJrklH6N7d1VM1d5CgYLL4R2lxCU0q/PHDHoFL9eppmvqgK0itwd5UkeANMejv2N/qDf'
    'tbZpNM0yAVSadCj1K1oSeW4psESUSc5CSvXXVNVl4gpJ7rVjzG1NC9D2n0HAlKi67ZTsGLmk08bRBCXSI0V62QgPWn6Sux/a/YTN'
    'gpq24naFeCPereA9cJRJYS7xNgLyfjRPq4zFo15U4A6KQ6uJ66e8Qq2ycIFU8woWdcgLesFLa02VGY9KjfHPNBp2/L5S75UhYei4'
    'Ea4bjK/hyu8aC+IyMhEYeks4E9JIw/YFzop2p7+v8Y3pBGkcU7ICIu3utlohcKm+M6j17RfHDtbqTeq/qsnyFJtYghdDoIVpfyuP'
    '1IhHKnra3DSHEc8W4jG/lcr7BWEiNcaSacb59wVbM4ui9YwyVSobLyhgrQ9cZ3CfQJymhl28iZKAEwRQQ9Gkssf+xoKLJRGiFe3b'
    'GTS5kS8/qBY8qPEnBbRf7Xn5euFIYAK/p6YN1nZxIMQtRUKslwcHKFKYh97GTM1MoMex7bl+Kt4jsa507tgoMyizrltdrcJ/BhBU'
    't5tPEJEjnrpFKc6GRIOAqfrUn+Zm8wyuodK+cC7P6EU+kwvQJm/DpoiLu8bRfbm/LABNCqxaGKvC5imdG1ewvVcWlCJF6+ACSWff'
    '5aLDFkSelYarvSksrtfr5ePilrkaRHDW0KFoj3LcsmyPVSKC4oUQT0f7vez6a+kp19+f0AJvkudvifPlj/C0FKVTSwj5nI5U52Zt'
    'LgBlSeJysoy1lJOkJHMzb/QtS8gryKfkAzhiiVApR4qKjpuijRTpHWZ3FYiedyc+WAZ9UO9DheqivMuHrBY5hZb6SZJ9gKH16pyM'
    'gqCvhT78ptTZsgQ+ARNPFY5JIZVrpJaJUjlIPm6JEphXDqYuzWsut+GwE/Idrxz/XdjWa3KsE/djM85mQzCiUTZjp9gdlhCNiI8s'
    '3AyTBRnRLNiSzsAOVxTmzPu8GttCDfnVexGFhCq4H+CIL6TyiEjihYtU8zobccyri2Jj31QfYXFVja7wjst7TvH/hYGWfFX8Cm96'
    'nDHLRePq/nPuVJLd46RIcUYvsJkOYSrISFoQwsSb2BLxSHxlw79S2ipLalywj4IxrHWK1C3VebOajCrUNJ7cEreYmX/kMGI0aplj'
    '93cKNF2Q/SGWN8OHxLX0xMEuwh2Blt+vXiZkudTnPrrSjPNkAOeUhZBiBzkDKbGP1IQ1JBtRXVl+AJQ1ltkghzQnM2+Hrw6i6y6O'
    '21qlDgoba7yNIuY9Xz3kl4gTNkyWnPu6GIsCf6G6+kgX1lapw1B/thpMW6QO/KuInceadQHiBdGk4LIzqSzdeyW0gTFaWLQrRC8j'
    '1tSBj6kziGYBZvpGJilFFEQETe0DhudSpkVchBNJqaqYkXSF1XGgmH2Kt37yEYaQNv2U2RTURI5VmCV8AK/TslH6dvRk255CpSpC'
    'aJuiLOghGCBGA0VInBhebt6jOzTw/UmdAZmaVp5sjrsTxKn4hfWSDOx00EjKP7UgGT5ZYkaWhxgplmskbHMVIFdNQ823VS8Z81vr'
    'OZR0w4LPx2YIhvRs+tcivfpdsUuHb80a8s6sIe8TJD6a9CxIhUoEsOmSXumdhMJHEu99O14iTgSXbS9UTCkTITVkUWckbVO3V5jf'
    'pYn/xYnSghuIEjKrv7mER6cb3ki+b27yIpcrzKCQOUwPSXb6xGy25UoQxQpTirg4CPjFJldmQfxy0ZMSzAV7H/jQJF2bQYr1RnUq'
    'kxG8QrGFZnY0oLbbarudrVTTLd734g4phf1HWXhc9h2bwX15ARC4WcMwxzfVW1Az9RZSsqsrV62SOsqnSxcokEXbQEk7picXlxOd'
    '6YlJURwVvbk5hj6ojuQarqTak7temjNS+MLECUMY4HqZpVieHsPzX0vajcxROSRl2cApm5txBpKzq5ViS1kmLKZHLYz+frUGI/tP'
    'DP1PJXGoMsB1z43rVawamp3X3l5fA6oIkF8TS55rOd4glhxiqToAOUXg1TntLARddsQilysa5ch/ZapU9vVYh1iUD5Z/EcgmW1dS'
    'dvkU+JBXxG7dskuz96Xd41zEVSsjWZPWFlWdy70gQnUX+CmNFfyUBTqJvHwLVZbCrNm4Ol2+mF8ebpH6V3Bn6A9mYUnUc6nVEaeR'
    'FxWuS6HZ7buZGnYpq/hPq1EjDDqZAGHbLYA4sQh3WJHS+KUsn8rHPeYGlSOmTOhhq5WLVO0HtnlfewIAs7D8hatHiEG0jz5WhqYb'
    'ssTL8oCZ+HXhhs5rW2CVBWsUt0C5DGPftexcon+8Xsr3uROsZaOIYg1QegZFNYuWGHysjAKwvGgkKR2n3xuqZpciHUtexOoz+fdM'
    '2+qSV7P0vSlQR/694bBvWYMcqBRtLM2lnioBqbWTCpDZF42iwMz4RVY6slnw4sytyj99twihmZironacSfHOeryO0mUzRGgq66jL'
    'kouLeInIziY7XUj5EG1j+2FmujwOMRqbrKKnguvPDClTiM79WCOXAFI8MhORnz1Zr8Kb8CIuk1AZuLYZMNvc9vzZaIx706FtK+bI'
    'RGucTHPybXErXBo4rZAUb6JSCQQqfcuE39PzNUAS1fPgTu94olhghlaEYTxdRP5pSUI8Yc6lsY/I5lENyoX7ZZXlfN1nUN9ewT0A'
    '0Ay1L4apIBgzrzuU5Cyn0LGlSGU/qxmIUjfzAYJxaG/frU2ddOWfVcyQbpX48npBadOMYZDuJlbHBI2kgj3Yr7TwXFC0ySg2yRaj'
    'X2/l8V/u2C2Cvu54P+t8wRaFB1hWHmg9NMsKpy0XRYwPPcz8SI5L5uwmHT0g+3IZnysNpFml42mwqMduWexuu9iXwD2oJblCvJC4'
    'QYXEW+WVSDIgmgttTlm4vL2WJJM8KXWJ1+9L+5f1V5SCWd47KwrjT+wVky0NdWXzsqToO40Pe+QR/G/3bmf2GaQYol9RiT0GMVfd'
    'vJMuNs0lUVkp89dtm+S6Tm/cFZSpW7xxJ7ZvRBGD8gWJnV6AcCc/T9Hmva6rq0R2pFeuXrbTvSzaZfUTAwqCQ5KxLDSIpFCjbKk9'
    '5GhLkyNIIEg2Xop0hqSyh/L6XUiinHGtRqEr1bAq37AvDkxJgV1nX95avTPrG5fizl6ZI8zCvpbI2ULQ8zlHmRyEV2YdpTvx/Kjc'
    '+YXz0TdDJ0xVP47X9UoVgJPHC9cmbr/ntqo1aUOeXi/Z1FxWASW9e0spp2q+WfY9jMuDCKaRq/mZfq648dUiqOStfi3DMblTfEXn'
    'APXLDLSs/kp4aCerJ1OMmMyfxUoudljDY2eqCDHYdmt6i8ICtWEQ540PzMBatp2zWMSWV6aMPY45A+EPiEKU53tp4f1cJbKE+eIm'
    'SLoamSaS5ghZsd+LfhBnr4ljKf62NGqmJICeZ90WeL6wlzrfMXy9BEkKvKaFMs16PRrPJhjbb4ZTmNQa+WKR6JQGrIr3y8qJ/opS'
    'ovkyosxn1nxdpEZqPMVJAwuqgUot8POH8nEjnMheXbumwJPKYZWzc1P7ETll5peEl7Be6YDUVcMVf2G/oedMp3ZUlIyZ92e8ysbK'
    'QV2YxC1lr4tKrXTcl/jBEoFcc4Lz9l5+puYHDrFd4WUpzdnlFGRao7LIqCQrlFms3Zz3vWj8XPlYHN7ZKc6eKz69QgI3sB9t010E'
    'b1tKXi8pspkTkLkskWy9xyKWKoBJs1Z0+4HmmwAqh+0lHJKV8XtdyKUsxnmGAkc9L88k9l6XLpeS7PNMKlwMaMqcMlLnpLFf6ZPg'
    'NIoMiTUMkVyZqrKtAc+uyVpPU43V/Fftj6EzPO/9ZhEFcbojPwmyKNVdUnO1dFjmMk0ztJFvJ/vB4mJNVAeKd3hWLoubNJxXw+N4'
    'GXrGlZx6RjrqQufJZa87va9efn6f6LCOjaIIoLaLWkvZk6xONu5eURxb+ndpfelB4IegEziBNBWL6kvHAay0+OVSiW0S2LETRpMC'
    'zVrZ2NRUtLXWjquGv6qqnJpzrfxivVFdIXtFhDDjxcUFuRiVsyM2Xh3Snm5gI9XY6lEZ/JlMPPRqqoaRfslL+2DVV59sUxw3+pZk'
    '46S5kjphS6r8vwXwgvjxDw1+dvCHBj+FHrVFPFIYFE52WHdFrYjjxPErPf+xEq8zscwqCgtVJGriVXLxSOIP4XzS9108gr3iYFE+'
    'vxIf4l6hsxea8F9l60NyqHVF0yt4ojV9Bh8rRqVReNuot+g+yJLME7rKnuiV3MfDuXkXvdJG2is80yzohx+3Xfnlh21j4w2Gzjxm'
    'UYyWYDYBqKXo2mOta6KPg4ypmlbTxrWmfEHRHrupYRgAhKkrOjO+FBpBy+3U2tJFvd5WVLejtLela9CU+thLnqrBt8OW/Lumvywc'
    'FLBDf9mgeoA1pan03FatlYIbro0BfS0T0Yf/M7CwVvqhpi3sN7CX9jsBZELH0Gkt27GuKr3DXqZjlXdsLOwYj5sNfG9Z322lp7Tx'
    '39piopi6s3AZ/mAY+lhrIrW2HrXmwvael1JYl+DSusfw4UKTsFYXNRjOvFezg2Z2kemPdLC9rsJns94zFPzjgpmkoa0Ey69TbwNM'
    '+Fe6irCNdZws+mzXjSZ/pia92qurHdZecnXhiCb+0ulDYA0T8cTIosf/RerUar1a78fCHmjzYZWlfpisUBXX3qMmXYBPmHZdvlDT'
    'rzs/0siFZh+bmZeAVACbxmGXPjv4iQTfXQg0OVNKgEYVQnlGPq/M6S8XPFo3kTz4PUDOnmHAPZkB6zLwE+Q/rZpR1/B/GRPAXtWj'
    'NvCnxTyAnUy2DNE60FHH1HC3SrQPf3AhwOV4jmsw5SqiEy4mkDQVdSEIzCW+FAK4pmbmsSuPt6aPa526zIhBUvVq9d4RCBWQNL3t'
    '5OUOrh/jsJmlHCNNBD9WgLuG4f7LORkipd6CWelJsgNEH1xWD3VZ8mj1HrwOsgcFUFNppwbUa2EzEuAkXq5bspACRBgyHtAK7YFU'
    'rnfxq7wW4AZg4lDryq8jo1k47nt73vfBIF5C5zrReTOmc13SsLS2ROfxFLeV7riuarjQ+Jem+NLlX7rIxuiKHn9ri28dsFdAFi4E'
    'Ho2upVwFSxeYINRiamk14T/XqElXgdbUDv3BieoAOPWOlmUrmpZ6odWsYTs1oL1U88B8qSFsoibaWaAurDCIidatd5sYwaEjyXR0'
    'ancJ+MegxnUw3rpD1NfRlPRLRaDClOiPBsiZ7tiguejBL62HU2EsmYkwWjYThtKmmTXEFMMXQQgw1QajB/bZHWvLO6yRQWZbK5AA'
    'tE+kiB2wL1380sQbj81jXLgoUOHyYXOAGqWOPKRmhKht4lKvLZ5Gy3l0VuB7NHTQNGAFuM0a6oBMMoEAh681+HexqoUBdzWWqLes'
    'q6bSuW6OtTZMIMhVddwGBR76gwlWUdJqLRcogVQJIA/4ulhTF/kOywgVSEXD1h6NsYHaLdoRpFC6OFS864KNUoP/TYy50WIVFziW'
    'CxjPXIUejgBsrQWY07VxZyGQFCK4HC0tRIrWPGy+sGnX2viJV5EuluqT8G0pwRET65k4v2Ic3cNObLFoSFTA5uPfeGXcST+/WDWJ'
    'wNYeLKX7ntIc13qkEqmHLZx2MDDg+zIDhqUALB9l87Et6YSoL1zjWtIRqctshsH9CkoCGg0aMDVurpQvPz8KlyvlrZRODjZtiZFe'
    '/kCv6IHyVWO701ebCkzkJaZiXQU92wQhw0mjVe/CghigzgQX8X8Snx1kpIuXR2CG41V4NPAnoBxcIxk7uJNRVNrIuK+bGXWlmdU/'
    'iN1qj20mQx/by0T6CmtY6w2awKSBkSjdWicEBoefxY4OTXg6WiUel5Z8v9zsiwLnfrm7AhbFYTJdpLkbyORRemcYAvEdPbtU4Nvj'
    'CD5YLUeCA4SLMnDNMPxYCUC73yLvq3yVUh/5dbgjErEBoP4h+Vj4c3iIeUUhP+THyq7rhxjV7YTxoRBY623kYxQ3Fjqc4zmr/FYI'
    'g0T/WtxQoe/swwxaHAf28GPld+7eoaHBgD40GFQxkFQ/AkG0/IFnIpACLr7JPnRcbLKBD/IhN2DMJaNX4r2NYjwcQGuYRing5unJ'
    'HHIlc2AWS9wQEJ3YT1VKBCYEheYjwIXtKWmUKOgJWQEvwmFSihocGwI9jGHmfdCmAZ1UjhuXFb7vKd7LjBigjkdwgbEqiqngrhef'
    '0crWSfIjC0KmqVOyinhbp4QIpR5OUeOhaaJj3azAHClYJtP3Il868229soWv/P2//19szvlY7vuVrd0ocDdO+RQvgQEPNknGg4eZ'
    'yKRb2cJLxR1crN7BdpjpwudIY8RI18ywdCgXY2cYlfYnk+9PUPI+P1n+LZS860/nVWVqhpFNtGzNpqBHsHOJqM5VZQub/6MJ246H'
    '8BbCxkHs4IHU49S4WI0Jyse3LT4eGiQeijHH3esRP+fPiWC+4I3iSdxdjVx2Z9Fq3WOZij6By841DOyJD2REQMyiYhhuV4PhDCcy'
    'hoJ+KU+Y04N5PAN/6gAkJlYvYP2LkxczUFa26M1iSK5fAclXxwoz0PieyzAj6qh5dog9JwcucjCBcVRxuY0csbKRlSRlQ2b9kO3a'
    'hRxc0RJveNGCXHEMe2IxxGPYRujmJWjLTa6HKVMwBJzZuK1iuPb+WBaxbVlv5RDwajxXazjqe3sOFBTYysPMGdzjru6l2aex7+MG'
    'H3D3z15oB384zzDFmN7EMjB9KTXGeE1wWZVbE69Wd2jjQgxDYQwqN/uAuxWlkdMHVXiUhZlRnqC0FOCwXn4aat5rDmya6tUAPzad'
    'RFfY9nyAMVCoZheoCybPH8Rl4z95fA7s8KcBPxYdLIHuILDl5c3xiXcZRD8NCHbAm81hcc+fYRIj1Q3+YxnAHtOK3soELmyqAxVi'
    'TSimyY191050Ld78H73kLXkUqWVfvOIlLImwjUpyu+ABGm5l64iySiV888dZmAN/gbssOIbO7ZoZBHjKnnyWMcWWY9lgPHh+rrDC'
    'RyiLgXlVFdR6MLHsESSdyHJVUHGGFYz6WMJ6WD48JuLyfvv+c4VQEm5DD5UtBT8AfGv+oUFQpuCepgaJe2+Vra+2PQ1jzo7J4QAg'
    'BYoCZAOMzX1yABxeT4scqwT5xOSpv8oaLq8wzv+9x5rHgYdsaAitML0DHpzTTbi8Xv/QmC5Ef2LMluh5DEe4thO94sB3uUqXcBXF'
    'QmZCopfzFY5Jejh+LMwzh9JOt123qEsh6/H8QlQoMaiRs2GhndDTgrGt0OM+LUK5vytvmO0RWDA9hoZ5UZsZ4s3+fOvKuMDImVct'
    'jB1OYZRaPkZ7SaCClAj0noKeh/kIFikRPNYeZgmLHowRre588RLYn0wBH8qh8EnHuC9aCwtA3TdB/DPo3oUUnTQDcxboPWR2X+gP'
    'I2YruXDhyQyskAjM9qxwMYQH0AhAiB+8XRi96wO9JHTxKlCPaL3R0otVYvZ4OEa0mrwbUVZv/g4uAsHPcSSUc4ynEUT+yEZxXFdO'
    '8YMWvI1IoBWLkXYwdKpfjro3W0MJZri+QQL93RIEILxHCB88p+yy93khnTkDvAgBK/AH9pIgsg+8/Br1iafDxwg79J9wqzKxO2Dk'
    'Cq+sIZU2IFcFs/DJ8bj1wZ8iKSmPpjuDZjxg8gjECX1+aLC72afwBK8ZiMVj+ix7CsGpbN3A37In/OEQuvIJtimqYfFzDTbQrQKs'
    'xUg5opoMKZTQJclK9Ty4BRKHAuJygx3MgkfbQqsUP8uADKPApJ0gYA7s20pg5pnIK6XBuYht4KP5xAxFm7H3mMnwEAix7Koo0Uia'
    'vUGzE+EUsXJ3nm58BUZcIo3PbcEWCkYAzPDv//bvClZAiaGXZTStUKqd6U/rypVn+Vi+gzWFckM0jfG5aRmcAm65qknqASJugSZa'
    'rH9eURBckdeZwF0jI/jH+hvmhMLrSjXHFMHYZTDgHQ4DcxC8CRIKuCuG5Kfce8949k5K550GDh7W+hZNnrVGTiBoHwOaUOM0GQ/k'
    'spd0C/+Pt+Dt/Mgm9OOXKfKfaYBrZyef1t/EbxjXusCKGik+iud1ZFEa2BREDHwvx0i1ypb2//2fZQxUr8Q2+5Ze/phR2TLK7zYr'
    'W0357ioCYpfzBXloU290iWdh5cYAEggEGlV6hK9lYLCYABA9KTGQfoYO2drag79vFBQFetEi5QOHlOQ3gv4h/ZJyFlZWQFJm/Ihd'
    '4sZ71iuddggDGaLSBOb+lIVYMaezWB4Fqz6/4kV7yKv2+QYEtIs7EHE7f4zqf8qYg7Jm+YPZBLPXVhNtrBY0WWUm1o6yqCIa6GEu'
    'WLksFTlU/v7f/49Yawe1bIA1R3DDE50OdeWzN3BnqIsKKzmxp95iU0rkzjnewSRBNc2owPMNCFtFDDhke34ggvFyVfnk+yPXVvb8'
    'QUimy5HTD+zT4dAZ2JkuodPMGvAHz6D7YeuNVDtrdby1XqpZWrgIg3uyb9fqE6v0yegZSP3MRU2CePtaHa6UPu33Q8dyTGBdp/wb'
    '3Jm5+NqLM01eSyNSrNqfVetKF9Qis3w65xSZXmR8Rl+50OKmFq03phuIVcc7klfea7mW2O5+PnMG5zTsci7GH6so/PT6LbEqQHjz'
    'OuxiXyLew13JExS3fkLLlZBIRm4oKsDDchNrkeicLV1cy4BkmXhBk0CSzq3Jsl6JxKhbIfK3FV6eA4ZCMeJVMj2nVLADDTfuL058'
    'CAAPMySBufzlL/T1r3/FuqVAt1ivm3wKuGwRM7xxWBOCzKvxrg2gbDqmaA4FD6IIU+EOwINE6W+UGFiXnk6YiXyfQ5ReN0AV6ETG'
    'PjHqYYoZgT+jeS8K6KCgoiK19pKOATVdrO1gBp6Cx2vAjKGydsH26rnftgoGoD1FUxw/3xLZgTCspIQz5aIQ3AvAIzpgeFV/5sqh'
    'TWlMfZ341lu2MyiVYYlSnnxJB9YoVMjkdeE1l46VcA38oYgShcI9nHFVvgsTYvZsM3LnjCSnSGaxMchcrcJfU9m6JE/vAjwfOMlu'
    'NHyPHdJYkHGAtTu5vaOuY+hKtLq5UjzsE5bPIeJjfM492MYtW7lAhT6MPyBxlD87opqsXhr/75EJ7IYBKTYWXz37LM0kNtcJrp8c'
    '6nCH4j2LCBjvcIh33gItRZKusoqGn3m4ZxEU7B6H4/Nb4ODBpCtBcoFH4GKcc+GKZje5AkIA1QCg7b//j39f2OiOMxqVtcnuyU1+'
    'xCY3Cq1MWeykLOzs5ir6v968OTY2p2zzn/LGy2IqqI8/yKSWjOowGUp2h0zh3sucfb2CVVBqDKXUGqa8MYTIavaQLmX2BNDBPM0b'
    'mjCZYtOsTFudAp5BuXVw66P4CVSbtnb857L7rEIKWifsS6kWbaMaTSedY+RKucGa0/deg7ADpJsUvvBKFl1DGvXrsUVp6TAr+FE6'
    'TsdbZrZTKRmwWfDjV+BhJSt6eG6HthRXhYqMLFTehdIxRcoa201ihwwRdVUJa+voYIV2pGfLrOXFO2fpH6/hMFQ+4u1RerRhkuMs'
    'PIiLbaUIlGJ3lFm/50cxTv94vjNIBvhavkNsiw4RSW1OLBhzZavYzkxaugpt68JORCS7SmxNgJHybLPbwm3opWJJWV8FHWRb51RM'
    'Ty+yg/njWMFVnjV2meJl4rUgr5LE/V5gHKfNy1kozjWaBUkEHu774Vkr/HrG3MQJZHYZe51IFkML4jfI1i1c579olQCEb45Ti61g'
    'HrLw8wFcLN831h7/8CU0FaP/hwhuCe/OtmUV+78wygz4S2DTQQMZzisQvkbRpUCnMCE+Dyam+G9/itb7+s+j/oz1tMDL+UoNJevR'
    'd/CKvFBoYChIchL3Al6fmOWqx/Gyfd8jDDAKRqU6xy08cFvLPLLQn59eRc45BRRLu1sUX8xnC0Uh/v5pAfgze1pHlOIqxTIUxtPi'
    'VjzwHhYxyK/FiQX8KMB7ZQzsIAnZG/iB9zZbkWRoTHEI1EIDG7fS32wxoI5eVWhRMxcWLKzBvWeHYU7g8TCEN4zGTo3mD09OcWOE'
    '/CF7eXEfl7gwSFn17JW8zYDLUUVhx6UAS+ImUkYDjeuZxTFO5Q5oaupRKNbxpDI1W8aymy0dYGAiaDHS5Yy7Q8NYIC+KQGEV8WJY'
    '9tjPXwaMqJiG3aAfa/6x0laar4XRR1dyAiP7+UfCqNZVTWmKPD4Z0LcRDg/+KSOcbVrPq1AOFieTvGWcE/xHEY/tSaHwCAnblUOL'
    'ynwy50l8CZbwQnk/pJABZJibcSAcj3n0PcG+13/RcPSkkhNvigxhdr+ptN1ap9Z87L68ctBUrbls2Ojj/wXgd+PZKAZfB+jfBHwf'
    'ZGIa9hAP1cXLIhrxV8D+GtS/foRvW4NUb6R8DV4KQbrKMsQcsMRZP3a8X8qNqMZcqvqk9sppZmcASoyCfv4HcQlSUWRs/ZIlsghd'
    'b+fcC+IGUYXIJAtS5CDblqGtY4eb/yIhKA6w9X0Y8vZ06lIYLcuBYA8tD+vGltPOrB3a4WFBtGymqQdljbFWZk2NfJtvOfJo9lmI'
    'x3Uxe1z4tVbrneJvk8iGwKEcg3CMwUvMRvL5wLH7qmLXR3Xlv+ChP++f/OAedFHg++w3U8Ol7JVYHV9H4wbaKtkWz0O1R8kOiVbA'
    'ch9iMJQ1duUtGj0rcBArwbxpt0CzXzlQMwabbZb/QVu6AidF+x8xgpblH9LeeZAzJn4hRhfaRyJvIp00Ia8rCh9IAssJ2hnLdHDE'
    '3k5jHSMSWEtLd29lbxblZ8dJ8zC0wcCeRh8rPEu9Wr8Lfa9qTllWJpjYDbwgmyslzdH2/p4TVBRWi5xVj/VxSxduOFOYB9FGeSPO'
    'ZJQGi/wdjT8n/bNapljv4cM/1Wq4c+kMRBYFhicA97Gx9DZPJwoAfSLQABBLgSHWJo9kh6dCGGGVW5oYJzK0KX4fD+UzXbeu1GrQ'
    'kbDkIt8Mo9jFGl/2GAyVeKecfJZ2AM3vmMluHXusogQ+zrrp2kGSmiX5Oum9S9peKfD7s9upELo9/8lzfdPKVKgIM6UHRFI+Zerm'
    'pUYM+GwKgs0uAjwHK3u0FFZ2+5OfCx7auqI7WHe/MPaIvXgE/wfINSmjshRenN3PbLrKIGbr4tWeAixnK5b0b+lSHFKnqeH/ll3u'
    '0oM7kZfHBL+XWcLFDXCEAMmnMLfolZOSwO4933uHwc737ATKN3C850JuJ5ZGZoVgEpi9545SbERi+RbeYusCz+PwRxyAiW+Zbspz'
    'RPLYta3+nLd6yXYmGBLGetIdvwH8Qud3p1ufh8QVLBo9liepsmCmwRgjUEIlBA7BRAie5UhPUDKW64dREqaUKzOTEt00VCccUHjd'
    'XtxTQsEr7e9RM7sgDlB3Z5+FS4WeYxU/sqR1YRY5M0tmKLAx2i/85XPE2y2apfQtjNZSJuZ9NgQLw56A7P85O48hEDkrVUGa4FOA'
    'SWOAFDaf/gSkCyaDUNgfiAPXx1A59MVToYWh84yy1BmyRMx7WE+K2cfULyeqK9+5234w9qnyD57VihmFoCZEWJnc8dh+KfqmQdx4'
    'IodvinFwGBH3LsRAOHgPoGHSZR43SbFOBOXEwUY90JmdiZSswqWSOAGA79qwQ2VqVO6eO3NTlOQMWRmhLaHbCKnHiauEfO1pzZ9G'
    'YaJu8V0sWTxj+XngI1h7KJ61inDKD2e0+c4JeOtiHkb2hDDESoqADU75P7g/DrpNLHJxPkzyKYTsFQqgRIOdi27gNnx18rgsOr8T'
    'n0IpP5lBYxN7gvpFasphGkC/w1RzQi3rvx4nkac2CV49WNaaNNx9usBDIPpbXzDJlfJ7nzCGnhElgkxKiZhKoJMqo5uEiOm4218G'
    'J+XHxUCCwBiznX3xlbJySWtywhhzhZ3LOvpUphoPdSwsjYSqVkjHlKTKYFVFmCqVPUIwmdoNk8JAECcoS4Q5FXxhDz3wuc4EY7pk'
    'UE/nONfAH2yxrKwsA5+CIeagxzehuxCtRZAAdkic2WZLkECSl4gdmY4bsmycIDjyRzsYOPMhnE2QubJ5B7Ewik3DmP7WEi0B3tz1'
    'ZxhAonLcrsMnb0LMLR7kmnRDplNgF20S50QNNQ+KYHkQNzxxQOo0x9wFLh2EGifllRIJe8MoE+gOP4r8DvCV4a1MTq7UESdmru1s'
    'g45CObwpLTD/eKEMxHMXMIjSep0wBGJhObKF2/Ny56jio1r3+q2ua0GQTNkNOZswUXaAbZJBFvSDpRsz4Q8cAua/2CoolCGPaMkW'
    'lDxZ2BtaWYlU+HndmfVAIiIl35ErpUZzwASKGIzsOkgjfpelCvBB0C8KreUIXRzOytu4oNMV04mb6V7OBWuVcCPY7Ra/mUg6XFw5'
    'D09Z4tBNPNsl0CE/kPt1GX8oJl60hrFFlqgulAjOGLHm0pMdYq3AIIzoJCPbDO068FDTsijnEbcw5okpTDEWoBI92jzqH0tbcHsY'
    'BLIzZfEBrH3SBplcynkOtn77y290fk+Fw1TZVCq6qrfrml5XO3WtqbUqVbzPOSPep0ACOlA5JLUJ9TNukxMgoe2i/HqYOXYcGM71'
    'CD45wthPawfvMGvYdLnmUGf9smBo6PUAVTDsigSFBIIlTGyhjMXJcaxnKhpI7kqqN4TqHIo3Sq/IZhRgUgQqmmB8oczBKCKuArAA'
    '3jDCoEe4G7LJAn2SWS0kq8JEv6qiIGOI4VlgSxUjVqiKMGBOUDKRlGZDYqoXIsifjcbKaGaH4Xq98pvyr9XF82e0tNz8MfkopgKB'
    'RE8pU3qCmefheGOFV2AX5TdAPBDpKNnp4XiA97M2gki1Z22iq48ntJC6CKwfZb3QEYS4r8bwoYnn0ZaKRxnAshYOPWKJCN+rK6do'
    'OVAVtlTVDln/GCBSsQluc2B2HH8lWVqiW1b1kfVszsPElHjHQBjgCl1lAoxubgJOKTwG5tlOzQQVRlFwwwiQE3OsKr+OVhHbwgRa'
    'xPOI4pyT6MmX8i2yE5OZDTKmkH59j8rdUGpGbEWFhRZClX+SKk2KoufzWcLQqcAHKT7BuzzqRVA1Yw99JBmxGukYdjLictqoCEbn'
    'Cimb+FiDLbfUwBB0BvZyWy1jeilrZQJiHQ0AtIdoLyNmsAIJ9/Y0yhmzdeWSGQ/spXuqU2TG6pxUVS+E4bC6VHUxKbwmiv1sDiLc'
    'pUnNJyBH5KCQYcAJgJ3blyIDlAGrUKTazlHkMWKPatfwsgub2UwmVlcFRdUM1rMbUytV02OEGUdcVuk3r1lSFZlu8DwdAxZXYc+R'
    '6uVY9M8kHNIqMkZ6uiq2mzIgYewR2wZLF80AglFwKxZz8jjMVV6qUZSyAV5rzdGWJdkhW0iM2lIxpHyMbJb45Tol50gjYlzHUAVs'
    'ZOqmmmEtUw4tqyQQErEwAqOm49ZEJwvnVKtr8LdbwGW2YSU4sKhdBxd4nFWHexcDEZEOnB6I0vIVoZpgKh1ijoyRic3XTjXmTQAg'
    'LjbhyKa6WogYenlomxisl53WfdFwPKGm8m7PJ9PsHZ6YJ6pxYbxf4I8CEG6sxxEsfNqawDTmjFHukI0ISgZMAHO8rLnOPWae0QmG'
    'JvIIrDsyjIvnoI4CM07BarDEQiqsM6fP9Xo8YhghjwtBiFEZwPEBcdSVfWmQWIonjCt1MX0kix5GbwL1ALESgv4VsT2kHTN0eAr2'
    'MS483i4Sqe+7eEY6w30oeUU9G0h1bkfEG5lunUiuuJ8nkwlZ5qrB0kmIUeUEWVDoxzwUNEpGAiGOknJFiXcNaTeOHHu4LEKeDsUE'
    'YrgSNap5pfGAdDUE6sIcgomCHPTYHGxSXOTI8UYi89SKBZVge2wjMOQpePFwOZak5waB77o0Gpxj3NXPCUPWtzMCXmJbfJuRpWGw'
    'TarIn7KOAAPk/xKbkCARsHYgB5YEnzgsU9AXjG3iUz01k6mf8nBA+XAt3hzrgJNjXSCESRsaAweN7dWTsCLiZxtjcSQzAxOWD6qy'
    'aEYwqTWdkVNFxpGEEQV0IMdF3miTZlxXdjD+BgmKyeZl8wv/qZqRm99Lk68xLsxjtZIWpZRvvcncbBS6RFVZRz76Y4mr41Li585X'
    'qUArxvyGsYSDscaqGusOwSalGgSlI/QYu0iuyF3wEFZWI575b5+5OYVyC3TDJ2WNl3UToa3UocKKA2LJInqS3L7r1biWLMu1x1/Q'
    'Nukh2DJ0Ah8MbrzH7RRyglHPZOShsILJAOOFMiboab5tnpD4xA5GNsNDXeEoJ5FDHN2mnBpCERNAcQo8Ns4AsB94JAYiWRC9Ocfa'
    'S6gax44/0meoByaLGdsmNy+X+dga8hGHFc5l4VxpJNIjvCtKCUBtF3n1UipTwfQ08noKy9GNZ90DZkuT/kRxIXi0aCw9aZWaoBJa'
    'jDBoJVSJJmlhYwTJYMbVP6zHVI0VVManRP0yWOtTG7g7lTBwuM8Y8wXQQsxQWlLNjy9xVH2DWOWIVVNcx8mziGCekC+VbDgkTRsE'
    'FMwHdvvxI7b58eN7Wd8QuoOTdMIrfXDks7LUrOpDyGZVcAWQRygHMX+bZm+TAS2lpiFLBlJfi0v2Tc3AZCUHKPRJ8Gya0/UqFTIW'
    'Cl+SLC0vWKKLOhvmTpV9fuafV/SghIFbDgtTzRhfkYV4QEY589CzvYl4Vqtc3xQL5242YToWO8mY8VNB7KwotDtn6hxfUQypyC6Q'
    'OHjN86TqF4f5O2gOrGRd0hdtF4hVPgEp7VKRC6A8KxTERNoNyAUgbF4bg1tLqJOSwWN7cegEGtXRmJn+yexUZUJkOgVDEdOGWNnW'
    'kMoT4ANcfktwJokvYVy2ddnCVOFvS2/mfUJ5K5OGFcpeP66nj013CB1OHG9Gld5RsDpoV6McI8kqxX+ELHAE2HfsR8Dw3uzCu+I9'
    'kDKPDNcWJUfYniI335mJRoKPV+5kILXBLCSbYEi23Ak6biIxAu7I4o+ick8RwyEe16z8S2WX8wVQ7v+lwhRhtEOrpILaFGUGczik'
    'LQs2WOG2GA4pck/sd6AtiaVveHUP5lBhgWrkb+cxd6RhIs8OWaCzEOjoRAwS36KPNjQqdivNqJqbUVasM2a1jI9usi1ZEi6y4enE'
    '5t67pGbh0GE6ENxEOJlOFFuFNEZWIGJhAd7sTDO4yC9DUKxY6VNZo24AM/9SKSzlCXPHl6wgYpJ7WJGHt4flg8XTgg/B8seqFtK2'
    'XeADPEM/kMxehgN6D9V7gIOFCdoCA8hfHS9Vzb0YGRhmKRfhkKuPy7KAqi2uMyRzHUooqUylYdGa0AKuJYXhlJLhosikIxaGNR43'
    'z0uxcgvEJbWIiQVqhkOMhBznBk1sO0pThRKC2kGeOgYTwwWjEJObo+EUY2eYYSrzTY49ALEuUuo4iyaKIsce7riHLFxmKb03wUbR'
    'ezl6vzr/tH9yyVnVJlju6IOX/NoOER2xpwyzY86eEbcjBK+LvZ3IzNDphGj75ESHs36RfhrHQcCcsKcwzI48lvFGamCjZ8xiTe+Y'
    'Hgz6hx3cN9tIGTfH7ArKeIA12WPIcWEzinUQUD3JNlwbAQUCYMA1GqKhBotPq3ELBij9lNy2CWMmZ7jgcaxqJ29Q2CJP+AQaVULv'
    'IvwJLzshlUFFvO6JSAxr3A5nZGNziJnaEvv52cLii/V8f3vveJ8lQcRxydLIQNkBrdoec14EBpZNGjLffWauAr7jQlwlsEGvQEVj'
    'KOYB8R8FFDe8AnGpvVanhJlKDJPFZsfHicQyeYxOiWR9kTQhDsbXcuIWZM7AmNskqyTnVrsZcycxQ9yd7+RBqLKuEAGReW8nng2K'
    'eZeULuS0AGRyDE3MY7kG+0RrwwwGVH+aR+kQxcYyGKUB7soDs7DQGyw4qOQ6ZTZQwkbpXSeiAkNhUXWh2CJPYZOffoQKVJ/RgJyX'
    'udSZoRpghrTyZogAGNE1NGEpEPJiAcQgo30kJvSwYj6AJxzeiVTlLtfJFB1/vCoYlVRCtzdCzXCcAbrAvZbpO5ySHkkxUyhXhsja'
    'hVMCc25Y7HVqXrljmR8tJ7kwpGMvGI65CTY0ucLNjUFyYZJbms0eechQIavzc0TgPXZokIem5oBObmM7Ohj0xX07oY1GRpQqIUVl'
    'pdjzYr65KkWIZyQjUexgLLTyvk079w4mhNpMD2FPkzRnggdHLyOYezvF1h9jc06KdL2ZRbtV6DskrJgsCSOeuJDPXHzYiRTXggsw'
    '5ft3eQ5FHMNmORjrjNtTVP8NdxrZ3oYoik7amFVFF6F8MBTTCuXlndRbJpVgFYLXjLxwvOQbJ2IvhfR7nI90wTlQT2jjlPwwuPYI'
    '9PXEaYfaNytI56cd7ogvl/g1BmNhiJ6HDVgkN4rkZRI3LnlhWSyaRNUYUI0zQn+IU+Gub1we75OPwNLA+Ggkl12shjtMBAuIRDwq'
    '1+JhxOQeTDbSuPU4EVvEN8LWjCv6UZCZEzFDJMzW3KtKuIgxi++PTV4VsAAcKhHOhO6AFBdR+Y+5eBK37wCUtDlumS4jBR3sAq1T'
    'sK0gVAvSjzmxMRWMb5YlkTJ4OxXyQOojErcQ/NLWa+KSoQORnFBwl6L5z2zuhU4ULojGVNYyOOYRPcRCLAcVt3WpWqLJxha7PeIA'
    'tVwgi9gZiUMtpO0oHsahbA8ZhxSqDtm6sQ+HbT713ZnNLbmYUgRHZL7f5PWQPPxk9EfcmhgR4bNzHYED8BB+2t9iytNMBPWT9Sjt'
    'akvKoEAp8in21kV6RtjsxoeFoPd2FSpqtowShYhq9TMPMQtziG2JkGsT3KIgImY6XuwGcPgBjU6GcQs+w1c0EIbtDhOHDxMjSC6R'
    '2S82LlG4WYH55BWDtpmw14saG8IaHUfAAKtKJ1wIWJnQ5FsN6/LY0EG74vg4raFmxQ6k80lX5pI6rSPE29E01bSrAVoAVgllvgvp'
    'VJ80QjCgxREbIWyBmHgDyY75Z7g3nBFQyN2meIvtovBdcDTFyFPMB4dviCKkstrB3zPZEVurkJPRzJPTLgv8ENErMy8JLh34Fk7W'
    'HOz+vXTcx/xfKtXESwpahu1jIlR/5lDOVxzIxIQ6X0FCkqBTo0A07eVCSzYTtxMtnyIwJB8VMYeycaTABQWFuT0A3FCGd20K6oDv'
    'GexWfTpfTw0hPl0FxQGoIzgi5j+n/RqcNr4JW1fOuWHEOxkwM9bl2fVJoNoq86YVz9s8dmNKxgjb6aJDPJlzHLceJlPXDuQAAb7e'
    'mYefObgz05Fuf5P5bHdjDArljIVf5A/YVNZ4nHTKlS3sT5avts49wdfClQqvcd3Pk9dkNevdjl8ghso8BfJZkEyvTLXBVOqi4yS5'
    'S/1WYc5vdjxjcjCq8LeJOubkqOdIZ9q4zDhCllhjMrU3MxeMtchhGmxriM6poQPs4tyIxFPPHJd2PGFkPd2nDvMCrSDNw96JKV1E'
    'Wmpd10BPKZAw25mtH56dIFQsmnKMv64q/ORH2nCTXH/58JTy9jaXNAWKsWXJe8WMFzi0gzMPgYZ4dR2OVyJZXs8JK1LV0Pkh5NuT'
    'H8NAwjGFaFAE2AzFmg4+h1N0Ko5+/vv/8n8zqKo5DYfRaLGSQ2SHadfsWDXSuNh+X0qRryvHwDrMkS2ctBiDI9TvGCh0y6wysYZe'
    'GEnAoEkrNQJG4bJj+aLcV9FPPEBxaetsgKnzvLmg2Wz6aTK6bFIrBXLO+Y5/XwRqFIGwzqYqDTEL32C6YDZ+ZOh4JA2qPHgSFx5P'
    'OVRY0a2VsFrg/mRYzdTRB5brc3JmwUqFOFv2EpMrTCOgGNd81XERZoS0PmU+OdYYFvJng+UHluCZQun3AYm4+JJYZHIj9dnCmdIG'
    'EPcLJjO/HEfNgk0u0W+NbX4SFjaTCtBVVv65yrYTuXMbw3vE0QexgZNF45KGk6gKfsgEk0CZgJk1Qans0anp2S5n9DQXFp36JgpG'
    '3K9zcImGaWMkPjCX7Tn57DyCJBxNEpDw4ohEX4P2KkSunJB0+RFzVRL1DOY4i9lKhno4yZC0mjCSWz5ZekFI42XsORHe3dj/vpn1'
    '4Gej2CkkQBhraD7k6b6k4YyTmkLjCOUsspbtjYvtD2YFiEq4ycYZPlMzn5CVoKcxY9YshxUQ9ttff/vQYKkAUu4MJSGWpJDivVof'
    'U4h4Iqi29XOZJRkkhx8a0CRrm+XKCYgubLBpxiJHIeS/qHbjmCLF8ShXvMjSc8JqTKkiphTPsod214Ac1yuEUdpLtSOebsc23Wmn'
    'QqT6lGR/lFb/Q0BRgr61eh6TvolviQWTpom/skVP/YEl77KnTi8+cFqMOTsIuXIBswRg8ZMUfEOuOksGqKEhmJAOdYTNY75O4dnj'
    'pyud44wjuCbUJsdLBF4e88kZG3SSYsxSRUFQkwRRvP8BI11/81ClUWbl4IrnKGcGeGI/lR4Bc0HZL0yFjw8+/snDoU+StpbkUi1c'
    'TRj1mimA8PplJU4LqWLwNC75pMYGWWr9ALDBZ/ct53NbfhT+6iV1KZc33qY441p/XqN441jZY04T9J0yV3NK+kqiwPJ/9uQTReBw'
    '+VLaZzjO8AMvh/u44Asz6zi8WPacBzlXfla27Kd7XA76ASeBuFI325hkHnNOH6S8M/nD6kbFRs0vWOxHaVosLDWVBTrOb8wCnc7a'
    'SaURiV00O8lZUVhu4s9RyWrplKvyrP80J+oU16zh1HKGOnQlpSEJVhIX3Ck6hoee5OfwpNrlKa2p58JUmqtc35ne8KWCjxex+Z0r'
    '8BzYAzon8Jw+MReOZb2V1WvGSBI8EXhSWK65CCefAsdKQz4KqHZscZ72hErX/CYd8YHFsalVnDzKTzW9RxNHzn6CmehSeyNxBf0G'
    'rjnn10S+8gcMU4WlarLUd7Br/Lj+QIGml9YkL+d07AltLAP1YtOiOal+FlVvQSV9f2nrE/PZtb1RNP5YATsk0xtlfyd14ajDFF4x'
    'syVGanxQYKVg0cCTl/5o5MpHuKDVz2NG7u05nRqXmFxvWCWiEUmHF61lJD3Tve771tal2f/QwC9xUUGp2FLyGJ2GxB8Mnb5LNS8K'
    'n7zA4AH+JE5uyWN7WHSHHrIoSr7ksb//2//693/73/7+b//73//t3/nzrJB44dPJwU38WY8dvlT+cIM/iHyh5Ln4EcezFjW1y59L'
    'rlzzK7hLUGXu2kUN7AmECLfvood/8IcxunnRc2oMvTQTeQ6Bg5PKgGTtPHb7M/7OLJEDFgMojtuieGyTUkCrLGRaiqTjZ+sF5Ll4'
    'vaGXAHLkSLXictn6FNYhqsfZMa+XCijx08LSi5kePrdDuSj/HlV99zHbhpXlLxIX9KJc1OEnjwxLSjbQ9bjYVnEVNHpmFzcBi+Ux'
    '3eJOpZ882ex5BRGcwknZWXZexAqm4mWsrZBNXMBKCAXHdMJr6QKWmYKxgwkWgaSj0v4Rp6MV9c6PMfuHnYtWBANtX6UOKb0SVzgk'
    'V2889Jw3+xpgwihw7kFfpPQHya7FqyIpQj4F/fYtoLFOlh13suBAmMySQgfoG2vPJGlBa7lkIGKOIg/oLeOMnbkLyygnHA3HUXC6'
    'CwaDsCNeolrxgQm5uZxASx8rc+DOuWJD0Ag7RCjmUd/psWLHD8dHqfsnP4CU4opwpBXXFQ8kUuhN05sXzBTukq5wQhFBs40tcCX8'
    '9+HQVtvtsuOK0qCNg6XopQr9/KiUxHG/Qt3gTBVguQj56xloQP0fEDfOHIKWsOg3EC9Fa9ZYE+U+meXAI9Xi6QHSGCSjy9vBkMnk'
    'VJ10xlt6yWcO+MPyn1iioMzmGutYSpESMksfMSpbF7P+OPNUead9hBbLWwNo3/Cj9PjBgM5Jtux8o9kjsVOaQnEd6KwAljP/xNkw'
    'mFnO9ktxT/xnRDJr4soj09e2SHtLzhmkI9mJJ60Rg6zxmDyKQn5PKbcNKTWXQMI4iLedtxNGr5PnBPppAeAns0kfL8qga3UZ9rcC'
    'WON4+plFUnLYmZc6BIkftMWrsfAK8Exsff3p04xW01RcGR7O+cTBgq/WTxb2/xNI+0wHg8U6HVsQcUzRopPIKI7Y8X7+NLKfVmko'
    'F/yNOg3PVF+jaCLKBN6Mc+Yz1QBoAlMJ/28q+Y59rKjjEHBvV3IkLEZ9tzal8yaoIHnfPWPHTSw+9A3fYjYjf4tOddsSoUQMX0Vt'
    'LFQI6C0q7biNMTpxewErpvtor3B+RtJG6nXK4c4pZzSfLDDYjv0cq3cCys8RIDvuiJUNoAl4VSPZBoIyDWhFBFq2S+PnpRiCbG3v'
    'Je8SRPxdBtGrXmd0LBrglPA6ba5cKB36gfPie2Afns8kt+Ke80i7u8zcYxK1xmTqmw1/i7W5Em8tOeE+dlXs+HhY/cDHFPkIHYQM'
    'W4wNyf4fdoWdwiN7nEoOemcxsGbIMrN4LQwMAK8rf/kLOsr/+leu30R+LrYTHVIKhdNQm77HYx3jSBiMgQIO+LuoyFFVmNJUVf78'
    'Z3QS/PnP6/XKVsmQKSy9knaNECgLHUrspNYM7P/v/yPBCj9IWLOAH9sRu0pDH+0vjGSFJ/bDQfpAFynoaNkxFgTI58mo4MyI3MET'
    'Hxrkd4vdcKxqJobxjGaORWn9YIWt8b3GMJOeWsO74pwMDB/jAY0GhRGsV3mRHIzV4VFBMxbtGNfkiKPDWB3NxAkYzaJCF6DYNxWV'
    '1Z1HVLN9l06czswItMEdfIlzDq7xCsSrnpsrC2R8u9xpd2TzLKRkRzlWM3jlH5zeePD/zEPwfpFXr5AqEQcUYPTBESPYoZ8NR3ph'
    'bIibySEBRmpJwK3tQVSRmzUHUfqE5OQ5cQRE6jRkuHUWJAVb5euHeKh4encvvyoROqndzK09OigvPpHjtWYulc6VDvBlgjRdcjeL'
    'V898TNefJuSi9oF/i6tJZygsRZj7z1FgFlaAhpu48ZQcyYSeG8b1KIKB1c2yyBPBa6oVloaGdk4Ihfg3SzgJL5BnzJemphCPiOrU'
    'YV56E/6rKHQy18dKU4W3bVQI6Lt0oJemK7qmNBVNG7eujXH7sTtuvVToGHY8PCdYq9WQgaHNyE9sFJcpzDK+WuM9afVWfAnlKKZ8'
    'oiI182SjLL1hirRn4qGGbx+g3k4GCN+lAbYUw9WaSrfWBhuzdaSpitaLB/i7pmnJuH4f0kZKZjztt4znqz1fOBz+Bi9ZXFKjmJ/u'
    'Mwv2QJJXtv72m1LhPqBNpZIWAhilKcWIGvhTVNuE3xRCak+mYLs4+BuhoLhOSjTA5iiby2LBnmQOwbUJnYvMruGOE4Zk8pdZZGoF'
    'i3t+trDDJv7k0YmiQ5V/USoOPqNW6Tv6cLF1DUUsi9KiADp29zl5cJ58nZqYEwy/vZnrskv3jmcRkLjbzi4xhyNc+13v61ZT55dZ'
    '2EDcVhzK+i8zVTUGY33rBrXVCcX8piM32RN4xAf7NmVF/ll1OooBdDAOPaKim5gpFCV5BRimxMJSKZ1FCmJiVZPp3aSooxBRll/n'
    'vU55pzOXf3GdrR0e/sniZxV2vb/F0oFBCvJX+1uZ7FQqB8CDq5MD4PAN8q6L4nxjWz6bjBVPFH0k+19xJwJSACyG8JKOlMBwIvHi'
    'kLmQRUp78jaffI4xoTtGmAvGCtSJFvRkWCztwol4DTaW0MsL7IjH48zvhYDuP0/twKFUtGFg2+58Mz3UH0mnuFHM0s547V9T6u3A'
    'iZInmQdIXechYNKkswotWTgaMLkVoMp/pTWmpdeLll4vZGaygnks3kBaMTW93uzpnY5u6M1WS9Pbasuuac1kHdW0VquuapphaGrH'
    'UNu9zLpSsyvIVg3N0FZaQb5EoLtEXKZ0JLhwMEdFk3CWIjEYYYJKNDUsK6mzAyuUCrMNh5QeDFQrXksTpXjR9+Taw4WkClyX01ua'
    '1PMNsuyTevwE86lmnuM57SzkFBlrfrpjVAEn8SnGI8ZVNcEU0RflxvES7nNWjS97iCMeChTDHA4SSAZ0MlOYcJKExvQ0jelpGhOb'
    '9hNezDCwa6wukkRrhtqpd9ttTVO7Wq+ja0ZCZYZRb6lqz+hqnV7PaKvGUirrtnrqIENlWiGVyWxQDBrBlXiDRHWs2kb0PnXAosK5'
    'vJ+dSCvVDisbxZO9Tax4bReRzx4Lj+Z9igYx5UYCiRvLCUSszENRezfIB0Uz2yBua5gumLQFfG5NTq0Dyy5XAAMuYI4q6bdWVaqB'
    'wcUBS2BDWUP1i0WefVyJNh6OXGGdhhDG1R8Qo+RVWMLNjDSlGWlKo+MlqYobO5wlxcxa9Z7a0drNttHstbrtrkRiWluvA/9Sm8Dn'
    'dB0YXWcZjQ3V7kBVMzSmF9LYdIvAiumFF7rAwwhE9UzfkyWomK6Nk2Se+qY1YnyFF0cWD/39f/x7ajbN7ImgtMILpG5Dkpk3pHtI'
    'FWLoAE6g6SpL2fdob0VpJiQuaAbzx2h4BbKYWuGlYVjyK2UDUIHMMdD/HFZOX2InMY551J5QCvnUN9NT30xP/SFTi5OaD/Epor+M'
    'CIyViECNAW6lAW7laTXJTuZlcVi61j8YYi2GuJ2GuJ2G+Gs+JlIGtEuV4Fpar2U0O61WW9YT4Fa312mCptAGfaLV1petr3bb7KrD'
    'DKBG4foihyVnFhE6hcT3IL4IchHLSTJKg5/xdVIVstcb8ZuNVHt935rn2ra2tmWFopFwu0RPEI1ZyUuSdgLvpGV+9vEEHrnbfVnO'
    'L+iBzmmLSCuR5XxVOdCRM1B46Cu7PuGqCEtnXwpBkV6zWkfMUb+g6dQDq7Z67D/KZyc7sYVT1MN2vJf2yl6IK8anGS/oIcONV5wC'
    'XAPLGn0LyilCr6GwMLdlHezAkyyU7rW9sPN/GnE5fOQxy3r7KHqrvbK3K6w43KB6w8v6+CH6YET745U90bHDDX6Y6tL5uUh3dvHK'
    'zjBdaFkXp6/lKixfWBRLaADPGMzQnl1Ka+mx7L92tTjEK1nJsWV9qSs03pDZdUOWEehvsSVdncsySdcqOoyUtq5TZbniWn4+FiOK'
    'SxGzOjYFRlInLVw7aeGqo+PqGM+EBUxQ+bqR71uSgG3XDRCqaCKhJd5rGllbXDU69R5YPs2WpvV6zW73F3q5VreeeDFgFoFoS1gN'
    'bFGMg8tKfgCIXH831pFHvpIUTOQH0aQ9JLICep46qUbqczqLUv4S2nLDGaPifQXmkmg9iUUUFWHiRqtJlRsL/WXoMiI3pyIVrZLK'
    'OnIyysAtGYZYBKbY56WEM6+BqVZxWTbK5bLDoiyuJYZTN0193TT1XYzNqS2rcx1Q2FpGu2loHVA59U4zS21ax6g3F1BbZzXfTwxf'
    'Lw1fLw3fGSjHKWVT79XVXqelqWqrq3YNIwVar1dv62q302x32q1WN+sw6L7GLRUiZvCpKYKQeNUybmgt44fGI1QleDu9elNT281u'
    's6u1Op1eR4ZX73TrrW7T6Gq60em1O28CV8uA2wcAEmizTsCMF3DfdR0wuSSIu3pd7aq61tSaakc1er0UwN12vd0xWkbHaHc7ndbb'
    'INYzENsciATqjFtJy/iVcMuQymdJcOt6p97uNvWO0Wx2jY6mp4m21wXKMNp6D0DXOs03wW1k4CZwEqAzHgot66Jw8Eyd/0IKjwS3'
    '1lPrMPUtsKJ0tdlpdmTzqdvs1WE8ervd08EO1DtL11qhByyBMWNKaxlb+sJ3HVn0NLVeXetoXSQEsEVbKWJQ9S4YoR29qbUMo9ts'
    'ZlebZqwEHV8/uINGG1EEQgJxxpbWMsb0zRijBCR3IjoNtVYXoG724P9uSwK5A+utq6PB3Gu1wX7uvg1iLQ3xE4GQQJyxpbV2lkG4'
    'VpWr2UAO7EBMWdyr9WYTCLWlG3rXgCUnDQD4SB2WXxdsaVVt9ow3DoAvJ8qpSXbvFJEzI1+igDp4IxleRpvROlmGzaIxZSaotbQ6'
    'DAhmpQe8u6m35LUJU1UHTg78pK212lqvt4zGF3ngnMlIgAewBziWCgYubbJwmbupPXrfN0O73aw2eneN5vb2t4v7H1/OR9s729+2'
    '4Rd8bu81mqPD7xdXJ3u32s7Fpfrjy+X+FdzbhwcOP2/TP9+etrd3or53Pr+6t3Y/H4x/3Djbh9AevL/PHtneGX83Tp62V/kH+u5F'
    '3+kT+r88+rb9C/5x73/cntzhty7+2T2f3xy4JgJ2QOCde+L3V/bbEb/P2G/DOtxR8dsV+z2/Pviyh99+UHtjL/Pbyfy+Gxx+ofcJ'
    'iL3nqH94fZfAR3g6/nHTur4iLI3wz2D78Hj7arRzuL3/5fvNtT8ST/fbgPq9Ow1bumf4Fnh2JoCvqHmFPZk4hs/i1u4Fvn82hj9R'
    '2Eu1l8L37c54MNlPJgPe/DGB+2dfPfh+cgOX9nt4edpP4N9ZPJ7dbTae/cF2/2nncfsTfG7vuHj94tvObPvT8fbRCAa993n7eHv7'
    'eXuv39CfdgB/V3s7SGxPV/vwebDz7erTztPT552nweHOU/do9+n+eP9b92J/vH+2f75/eTB+ut1//mYenO+ff9rd//5prFqHz93h'
    '/vPA+bL72f6y82QfPndY29+uoL0BtNf8vLvdtA929q8Ox0375/7vNGC457vbe0/bN6O97QvA/hhAf97faXS/bX96orUFfcO11D/H'
    '+zvfvh9ujw4bz9vbG/u4dp6+wbPfAL6rz9ti5ZwfjLdHx/v7o6tPny8PzgdXB7sjEwjz/Ng51r/M7/v7V1/2vlyMRoObz+rJ/v3s'
    '8PnKOHvCvoGIcD0esLUr/7O/C30d7IwGn/G5kzHcH+0DjN8Ax8f7cd878P6I4LyAvneubg6eRz8+jXeeoe/g8Lx5cbbT3fl2c6x+'
    'uQwfDxv6CKbyaR/Hv7f/bbuxfTrVPk3PR8/try8v0/3e+cPV9+NP+5d08en7+dmV6X7a2xn/577z7er7/vHn6cPJxSTcu9kduxdf'
    '2ndX02BbGx1/9vjl7SfH9rWv5tPJ973d//nvj+D23pfzc3/v2xVg5GIe7eujk53LK3M8/k/xrWF+/frQvp9OpzfT6879+eHVfOPs'
    'KZj1hxeaeWE+uJ2Hq9NZs3MX9nd8U/vmaBuT6KpzfXqmT/T588nunTF4fjR+tK6eVSt8UYc3l7Z57p80rn4Yj65/N90wbgaa093x'
    'bu8vHmaTydwDxXk4P557U+tmI5p8dp77w6Z3sd2dzB/Ns8BtT/V20797cCZfGk+7L6da2PlqWv3x9dXLtfFy1vncsnvqy/2V3ws+'
    'R9rTw9Fl9+W65R22bj4/bpz9eJhebvw41c5eTrtnc+hv5ppm++phevt4ftV5OVYNfdKefg/uNh6cI/fs8sn40f1yN24f3B3p508d'
    '96x9/HJ+5h0Gz73LlwimzTp4ud39cn55ff/dOvvu9a/73S/f1NNp58ifzb5Pwmb3tmsGY/X57PRLe3q3cf7lyR5Otcb2bKPzeG5c'
    'qpeGQPik+WPkT9Qd/6t5d3X8Wf62PX3Y/bR/xVb5N6CSf/x6hQkdmw9ACefa9c35Xue7fnYZjY8eP0+vHiw3Onnst/e2tdurr9bZ'
    'U2d2fT33nR+djYezT/bOfdM+Ob0e+uFzI/p60nu+OTwff49Oov1Ly9aj4cHl1+0z9/Zo3pn9GAaPxtS6vpr9OPtxdDCByXeM/vj8'
    'EJjk87yNUtTd8MOd4+Hni15/ahpWb9ceXz7s7becJ7dxF0RHpw9fQm8y1k6f9ei6ff3gzqaNndvjK+1cv1Q39rvD7raqbsyaB6f9'
    'sfbt0Zk2n43n3sudRSMdXu6dfbkq5k4744MTeujqOPgP4I+XlnWkTqP7a9t9uGpcaUeftPbg4cL7PFOP2tpRw23og2n0fHl965+e'
    'H5ydnJ+ND64uz/y+96P9HQSEdtx7VO+N0fbZ5Kl3wyXPw/nXh+tzu3X1/fD5/nraf+645kZw8eDOX86vB7Mr9WrQmny+e/zad6+u'
    '1BeY1lHTIJAONfXl+UsRwAeftr8zlvb9ZOcbZ2n4G54yt9WDT6MTeOAEH4CfO+N/6P1d/cC6PZybR4/+uW3Mz1y4fjMAOpv3T64n'
    'rb3pg/Pdm3mj26Pr+YN2e2Add7+73pX64F5/vf4c+I/m6OT6+fS7+/XLnXH94+z6tvlJO5uc3Ub7j+0TV/ve008PN8Le/rPWGD7c'
    '90y1cxa1tMlRdHg2vXu4395Wn1HZ29aMU6N3bB2dfG3cBJ3G9u6x8eVR/d6bmm2te9/76p39OJjPGvbD7LrX3mj2dvUd3Zr9mP24'
    'nBjfG5fRvNkx/dbRrPXSOjzuXJjTyzv9y3P7y8ZpoN51J6fIPU62zT3D9byvX6Jtc/fu26cRZytwAyRR/xtcg0+8QXLKB3W3L34I'
    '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'
    'wAilmsZKxe58dbW78xeHKOgb4bq2wyEu1zDTDXd2Ew+KvvSIA0DUZhuJqn/shmiasrQqlrw0ZsP1AU3qSDhCekPUQWBX2ZkuX930'
    'RgTrai2s/TYzpttzRTRY8ZaR0lVskEEMDkLObQ08yCCv8fs1Vp8IIUpGLNWoZb+bjkbTm0yOrqGa3O0rbTkLyemRO5j7JcazqBgM'
    'tCsRn89kvb3rxWKqsD5HMSZzlTXIsdApAEiA9AaGG2XFYLZSpJjBXOQIH0gQZa5zPp0PQh57pm8eRGAjXr/PsgPV+jdVyiiy3lTq'
    '5PEDecP8gIVtGY6KalH2W9lPCY9P5+3ZtSXjLRJw6RTLtyec1Ei9SqtW9up6Md1holuAKiF8Lh4B0I4gI6AdzW91UxA/RFGt4Qqe'
    'Ybfp16inaZpU3KMvR2LC9URND+sArIPde3Mw2+Jrg9n+Y1zD/n/hGObt/gwCw1QfCTfOqSEwvpCPBg09tx1Dee/LpmjQorN0t+ZH'
    'MUWV7is82bJDUDIrBAVNWzUw7Ti6jGSAU68E+ppZI1roSr4qF6IgHYs1wbG+5/Fsr11k8XWCLu/83fTlE02eXNYwqkb/4Qw7BzgA'
    '7AWO2vpBeAHaJe0G4QVon+R3ncTlTjkiYEySZ73wLA/DOVqXNdCByvxt6PyyYwnW55WmKBuugkz7ZSecJARvtA4SWaHvPR40oBYr'
    'i+nSmPPKvC4iSc6DvSkJepCawzfn7SzlPGZo1MlVS7GZrmRiNO+mn6xcXVnzFuhpQ8UVDniTxuLT2mPkplfHnhToBKMKPnpbf/XU'
    'AwebpDHy2Zulhs4TJP2re+6Yr5Dz38FZzLSdedglbvLG1zjmXFajOj3EKfTcNgUH328IPQf5ElKWeU+Zr4zt9EkiwWucn2vl06hy'
    '0AlXe8sb/xi22CE3EZ56I58+ZV8yA5YaERlvUVJyd7oA/VbiJpJ6RxteF5dLhly3U18X2fNkszWz616Wbre6DvsT+RuVG8/PT657'
    'pw72Gt3GnYKKm09kelSEtHKGiR2VW64IK5/4aoy/FFneaXaH6DCFuebURmgvlPteWwczJP1UKLbzY7tNHkm6Fd/W3q+U1s4mpVdy'
    '3qwTAnVlfZUMmBZdC7/yyq1VH+arV5DxOA2vW303Dx90Gl7hjo5vGaZByi1DuaWWW4Zyv28aLhh29Ir8/2v+2+m0YfpJDTco9kIB'
    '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'
    'b9y9XR4u8vnynvyC1Ih/T5Zn03s3/g+Szf9+'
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
VERSION = '2026.12.07.1415'        # build.py stamps each build with its date and time, e.g. 2026.10.19.1534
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


def about():
    packed = EMBEDDED_HTML is not None   # a built single-file copy (not the source folder)
    return {'version': shown_version(), 'system': SYSTEM, 'memory': memory_gb(), 'updates': bool(UPDATE_URL) and packed,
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
