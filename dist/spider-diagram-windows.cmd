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
    '++cD+BOF7VR7KXzfbQ+6w71kMuDNhyHcP//uwffTW7i018bLo04C//b88exssfHsdbc6L9uTrW/wubXt4vXLH9vjrW8nW8d9GPTu'
    '4dbJ1tbr1m6nqr9sA/6ud7eR2F6u9+Bzf/vH9bftl5fD7ZfuwfZL63jn5elk70frcm+wd753sXe1P3i523v9Ye5f7F1829m7/zZQ'
    'rYPXVm/vtesc7RzaR9sv9sFrk7X94xra60J7tcOdrZq9v713fTCo2T/3f7MKw73Y2dp92brt725dAvYHAPrr3na19WPr2wutLegb'
    'rqX+Odnb/nF/sNU/qL5uba3v4dp5+QHP/gD4rg+3xMq52B9s9U/29vrX3w6v9i+61/s7fRMI8+LEOdGPpk+dveuj3aPLfr97e6ie'
    '7j2ND16vjfMX7BuICNfjPlu78j97O9DX/na/e4jPnQ7gfn8PYPwBOD7Zi/vehvf7BOcl9L19fbv/2n/4Nth+hb6Dg4va5fl2a/vH'
    '7Yl6dBVODqp6H6byZQ/Hv7v3Y6u6dTbSvo0u+q+N729vo732xfP1/cm3vSu6+HJ/cX5tut92twf/ue/8uL7fOzkcPZ9eDsPd252B'
    'e3nUeLweBVta/+TQ45e3Xhzb176bL6f3uzv/89/vw+3do4sLf/fHNWDkchrt6f3T7atrczD4T/Gtan7//tx4Go1Gt6Ob5tPFwfV0'
    '/fwlGHd6l5p5aT67zefrs3Gt+Rh2tn1T++Fo68Pounlzdq4P9enr6c6j0X2dGA/161fVCt/U3u2VbV74p9XrB2Pi+o+jdeO2qzmt'
    'be/u6fJ5PBxOPVCce9OTqTeybtej4aHz2unVvMut1nA6Mc8DtzHSGzX/8dkZHlVfdt7OtLD53bQ6g5vrtxvj7bx5WLfb6tvTtd8O'
    'DiPt5fn4qvV2U/cO6reHk/Xzh+fR1frDmXb+dtY6n0J/Y9c0G9fPo7vJxXXz7UQ19GFjdB88rj87x+751Yvx0Dp6HDT2H4/1i5em'
    'e944ebs49w6C1/bVWwTTZu2/3e0cXVzdPN1b5/de56bTOvqhno2ax/54fD8Ma627lhkM1Nfzs6PG6HH94ujF7o206tZ4vTm5MK7U'
    'K0MgfFh76PtDddv/bj5enxzK37ZGzzvf9q7ZKv8BVPKPX68woQPzGSjhQru5vdht3uvnV9HgeHI4un623Oh00mnsbml319+t85fm'
    '+OZm6jsPzfXn82/29lPNPj276fnhazX6ftp+vT24GNxHp9HelWXrUW//6vvWuXt3PG2OH3rBxBhZN9fjh/OH4/0hTL5jdAYXB8Ak'
    'X6cNlKLuuh9un/QOL9udkWlY7R17cPW8u1d3XtzqYxAdnz0fhd5woJ296tFN4+bZHY+q23cn19qFfqWu77V6rS1VXR/X9s86A+3H'
    'xBnVXo3X9tujRSPtXe2eH13nc6ftwf4pPXR9EvwH8McryzpWR9HTje0+X1evteNvWqP7fOkdjtXjhnZcdat6dxS9Xt3c+WcX++en'
    'F+eD/eurc7/jPTTuQUBoJ+2J+mT0t86HL+1bLnmeL74/31zY9ev7g9enm1Hntema68Hlszt9u7jpjq/V6259ePg4+d5xr6/VN5jW'
    'fs0gkA409e31KA/g/W9b94yl3Z9u/+AsDX/DU+aWuv+tfwoPnOID8HN78A+9v6PvW3cHU/N44l/YxvTcheu3XaCzaef0ZljfHT07'
    '997Y698d30yftbt966R173rX6rN78/3mMPAnZv/05vXs3v1+9GjcPJzf3NW+aefD87tob9I4dbX7tn52sB629161au/5qW2qzfOo'
    'rg2Po4Pz0ePz09aW+orK3pZmnBntE+v49Hv1NmhWt3ZOjKOJet8emQ2t9dT+7p0/7E/HVft5fNNurNfaO/q2bo0fxg9XQ+O+ehVN'
    'a03Trx+P62/1g5PmpTm6etSPXhtH62eB+tganiH3ON0ydw3X874fRVvmzuOPb33OVuAGSKLOD7gGn3iD5JQP6m5H/BAciIkqbIAL'
    'sP/YJ7aHtWGvGx26+6/7gd9ufDvFh7T1kXnnmN5D+829vri5arwaV2/9affueHLv2tWH5+thI3qwz7vNwDmcDG70ffVm/wL+P7O1'
    'vvli2w934eT1ueHdT96uDm5OLm7W20dqOzD15tXO+LY2tKc36+qwGoz1xp49Hg+9t+uX1uNTx9o5NS/MxuRg/ENDyHdP1KpuNnqP'
    '2uvdk/bWvbtohfb37vrofmo9h8P6t6Y5cjzNW7e3Jsax25jYtefnSQNolAbb3g31wHKcY2s8PBw9unvdw359OH5+rt+cIleMMbRT'
    'm3JJfbsdCHLHodAigG/bT77/co//4aRuO4/b/Zf//J9b/svuDs3195Nv37/dHHpEly/3LnDA+2/hPuOF/5N/277o/2DL7hlJ+9vd'
    '3iUyrltiXEcwkzeMcQ1hfm+IceH9ve7b08nubq89mjZPR9ftG1PVq8eT03O3fde6MpvH3+/CQW+snniT+9eO3nu8PW9tHd3t2ecH'
    '053TFvR0djK1o3BwU7Va37SLavO7+1y9eLyrH9z0Tgx7Omx3wlF7qnuvXc16M692/PXbB2/82PQ7o8Y3eP/85Ng7bU3uqvvTsx9e'
    'zdSrP16bw553dx4B9wqq+9bzXW14dBPdPDzWO9317q51foNEWv8+vnl6fjx+unOrwfV1/ezqMlDr+9p+6zq4jqov25pabW3tN6p9'
    '6EnFnr43zq7q3x/Xd59ORuff2zett6Ow/aP1ZlYHb02n+njxfaL9GKudm9ujddO5b01eTtX2MWDpYEs/C89u/E7j0jsYj9qNwUS9'
    '1u0jLTJvnqatb8/e63N0czgZ39WHlqkPXjrejjl6nDw2TzojDbmOdnaknb/oP6bHT8HD8516Z95cGW1jcvr6ML4NtJ2749OpU/8x'
    'Ca5vDp/tmu5630OjZo3HR83RDgkUnL79enb+Fs3vT96Ha9/2ejiAQPDyK/qx/Xx23xjUgsfvbmQEhurWz9Y1cz269rzGHsibycP+'
    '+O1qcvfdPTD3Okf+yd15fXf75ftpODmKbsev6ug2aEzXL62Gt9t91XrTb/fP6r3X9Mz1RqAFzd5Fc9f7/gz/uPD/7fPI1m5ubO3K'
    'O5mYpnFx1rwf9TrnO+fHXnvLCqZ3t9qzu+/XqvvPwd263dSPoOlq3e82pwfX58f1YNSdNgJrBzj6uu+Nmzft0fNLt/7UiNz6wZs2'
    'HT+f7W1BdwH862+ddrP+qOvXFtCH1tSPtal2U1NvvjvrteHO/fNweLd11q9Vn5tu9+G5M1UfbnZsJ/r2XD09d+rq5Jt1171zj4Oe'
    '8fq9OmlH5/VR6/b8rN/pfNPeTl7Xv7UnF9rVa9u+B930xho3O5d1MxiNr4+Nm+vnxnHzqmnuTo9Bx3/r7tTct71pxx31Lp3j9k3v'
    '9Kx+9bx+1DAuGp3eUc14ANvlVmuZvaeROj6KDh4Ne9+oPbRqrRfrCen/cXvaujoLR/brcXu/8fg6uhu31PZBdPJ4u9tTNVW7mFxP'
    'aztHIMl3xigPbhmNWMBmOGXcMclA9MIkw3ufODizrq1r/ezceD05uG27RzpMbNC5qwUH1R+n50+NtnPffjO6bydvB9e7z/pp5+3u'
    'tGu97u/Wb5rVvZuDUXRtReb6m2qb3vf2j3bnrvOs3Vf3rgPTb7oTbdR+6B2dX9QDff3iFaZ23Ow+j+++N54bDdd+Bqvs5sa9uquv'
    'g6CO1PvqN3viV49Optb22+RmctjtuzfeQdU6sezX5/31yfWT1juamN3GxAyet7ru08OpcfRsNKOrp/7WVrjAjxkN6rdXA+Npch+t'
    'j9+6V9rz/n1zd2CP9y++d+6+66eTi/apeRUBYUyrh7Wnbw/Ow/qFc9m8uWyePU63m+f9h/GRp19P7u2LzuTadv9/9t5s2XHkSBu8'
    'r6egsvUrz2lmHmIhtkxllXHfQRI7WVW/GisJEvtGgqUy67u5mQeYMZu5nvfqJ5mIALick1klqVv/zE2nTHXAQCBWD/fPPTzCdYWR'
    'WYzBuOi4sGdtQjhuMnye83au6hinu5GskWOJlfBz0KZlgqVxwcOmdOkoicENl9GZj+aK02uNmJV2OQCMOJy6EsbvzlG+oJO2xusB'
    'F7W2iduMHElDLIpaZ7w1U+QZgKshPQt012+mFB+3+hkurExlfDptoImFRTLXD3EAqdJRrWaiV2v45jCiVt5y2S49wNpmGeFpeaRl'
    'sUZMiWDMXnCg52VK4qbWbMDITT8P6aYut/jW5GQmMmsMD5yYHHDhMgl21r5cWnvW2jT9i+m6F4EeM/h+wODLDn2g89JkjPGJT42R'
    'lqpRK8EjdrDvB6DWckFO4nIRc5qV4xaniK3W4jiQjtkap7njmR8Wbd1RHYoYLspOR69Mb02dpufWErcsfmbP4lOX65zmrYVpbSWa'
    'UAS52AucwfW7hSW2s3lrTcyzs1PwYnCekttusTYTm/bLuEhTGxeaUyVuCnsyN6gZ1YqVSDoB9bdnlWsrlXIyURJGZAShOYsGy36+'
    'tRWziZUGrgVqfOw51o6JCzCIIcOWWOHJLXowa9rtMsgLXLGVXmvQPg2YY4cuKXy6i1p9vcAdLHSdWAQ4NG0mrjZk6eOa2qFcyyS2'
    'HOV0lC65ww7iPEoPuKljgR/H+mDApB3S5UQqCFN1wLmtRVOhjxe8VabWilaa22jNEx3Ds8PmuuWlDqM0N61iGrTKDZC7GRCFfofc'
    'dPMj+AhrlazlwI+4KT73wbQdEmpSXPhRNz8B3sNJ23GywSNnqqybGB0k3HIsFp7Zai8tWAiGj2Uuc9qsmK1mWWunRLQHdHM3JTH2'
    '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'
    'aGjQP/E4xHLmsn5DorNNXaUjGVfg3Udzyejk5G3v7eCI/e1srNkDdlVA4NcWd+FaL/ylEDXSnWpfqEO2U6OtpZ/jttp69fKi3N2Y'
    'W5rjXy/sr2376xN+PTvQ83sepY3b1BLofrrsnda9uJ6jzvLPS4w5UtD6/jiJ8h7eDuk72rgxpwudI9lqwu77sx8m6fg473IoLJqb'
    'p2n7yHuzzddsw9FL9pd/Xoyzbrkxt4zsi7X5/bbaorxSQfyi00luPfNu2A06ZGZXqTnJ3LOn9Ks9RrH4MTyjjqHleKAGac+XTLdN'
    'MN9FlwLp0QM/u99wvO8gIGbe76Pt+B1N2oy4jgJptrm8tE2sIDDJ8NM4f6Fg78NiUFi1lmIsY35xOBngLxGA6IIbf4l/uQ7ofWZN'
    '9qLLOp4U5Q/ZaBDhx8bchJoyh/fp2XahjTJJtFVS+aIZTb9ti8GEPfOeZeJlBTMZsQvbkRTvolYnrXaH0nH5cVJHXOhfj1i4fV6z'
    'yadpSGftkQpr4g/6jMXOJ3zQsoNEnJZE+ulbxVlbDxtcfaaTl8TTPy/jpcQThg7zcmtwiq6cN6NjjkH4I//7JvEkwwt2M8CX7qWx'
    'AmAVUIy30cMIQQ7PVXtMSZ5pCVeS1UvfRag8fKQM1NV1KRAvoM2wBg8Si1Kvn0MzaNjXMBFrMvDOUGyXbbDqQg2hrW6/HIkpwOlY'
    'Qw3AY4pV/EnL8xRA6ey8iLHoTBFacXo16jZ68qwn6GmG1YQXVFMGGp6RLRpp/KHRXn6y8oQZ3OXVPy6vOYCLFEHVKP9KPiTZe7n1'
    'OB/6bRFF+UbN5RMWXQ7/qXY/O2TPX1xavuUMVjHkjrGArOuyjs1ii9WnN2ka794g5rDn5svuklAx4wcK/ts4gx+l2RJoFQ5wBnxs'
    's6stEdwV0AJrsXRQNYcAG8JKQ0yFDDysCFWn+S2OfHIbRxm80HhmD2te8WlRPz41FgtM2t6aMRe9HTVpdW2JlrK7bVDHkCcq0s8j'
    'gYmVCqtqrUNvlzg166iGp0SCIXy36KiwdbJlM/zHv19aWTPtPiduKepk5TkwKZ8/QjuP8mFxD3tE4CRUMQyPN9a7GbiIqiYWGhJ1'
    't3h/OnDGeC7VJ+YhxATUg4+wnAV0tgyDHqh0+eJLajHMBLMRXM610wlNgOLjTTYx2x+kOVO2K1zjCpXstddIMME7uTbpuUpsHbgW'
    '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'
    's7zIO/3L6Bxs9PlkNDwKzioQJm4TspYVnptZBNSMT44zpRGLuW696YKXOPo5OiWG3nYamewDS2alSSQj6xepW0ZL5Q21ZDTBJD2b'
    'E8wJtBMiNh06gvKhaC7gwz5kW2iWRHqM805rMmXsAwxHNMxOEd+HgWJMiUWU9on49i5REaO6MMCxI5VNLi4ViXvCpzKECG1PWgLp'
    'u3XPoBJdvMtB2OHnjbhDI+4nIrfPR5OjDiKtMxjAmbFh9MInnAEHAYko116+Hy1EtLMfRiWuulVRt7wGyNneDuwa4xWa/6VGgGcl'
    'rdh58/zVFiL47H18vr21u7vFdTLckTQQrWutPkGo5kP+XwNIcJrY/rgh1xL/j3Ltmzrfb33e/fR8m2ttfJf2Oo87rNL/7snak+z7'
    'Nf756PvHS4//KG97a9mjQ/75uPdoaVXervYep0+W+Ody59H3a4/551rnj0uPu/yzs/Tk+7Un/PP73tLK0pOGa8Dzd9JnOiC55tFE'
    'dTyNFPo5Njan1Ye/R9CUNhiGV4zSab9ngiLWy49G+DU+nYyF1xqDG7PVFOes49EZFirJ9oXClkS8oDfmJNmcjcL64Kp7PTcdZbUt'
    '77kcJOIfsF1dlOJgM4j9KcVlRahuo50nUy1rivifZiRojWCF+F3XrDMpAc97JPJD0ccxpOn/X0G719jfm+zT+uNRpMXnrarADHbe'
    'TrRbHa7obrAYXcPf4ZYy1BTWD1gkvpNu1D59+LD78+u329szRs//rqO4yw7Wyog0Ct2obQ3QwPoCCXXBLAvIp1KSuWdopz/0RBFe'
    'KpGoowxyjwSf60ZpYNEBiRWlHSJlUaw6Oo5MonEpiILg/glcFq4vodj0bpBA+z5TRVppIFYgbPBQnbR3SK7Ys11nr2pdCIf9lO+L'
    '6I2ZqH2PGVUwMwCi2XLoN8cq4AllHdWwxdKEFKOyIrNCRWyVc4mzre1r8v0kRLbsMkvB7eYIBFgdzkxnyaqoZOrR78oaQWtvX2bV'
    'QnaybnD5yqWYqHiBAEN8OYtVbnuBsHhL1j1y60i6ehBn/eSu8kvXl1+MJNLVQDost2CiJwAmYm4E/SA2uBwN+P1dNNeuEFuRKELW'
    'py9cAiXirjAtwRKrak83VXlqYy1sc+g7aKGOstFgryBZex+s6oA4fnj6F4m7j7DaH08/ZLTDG049G98vUEKcFxhx6GPpJbYvrX6D'
    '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'
    'RZMpEDNNlyqL5DhdqO3EjximA9Oc+pp+ara14CG3bcBau4136zMygd9n03lynp5ldUPEOAPu3j7NF05Ho8bo1EJvXnX7jfaEzhc9'
    'EIENyftshU4fpbKpp/VehD0ko/z4NtTjivENzDyaUKRCr7svE/6w+FhxhmMkNWACmsa9j7YJ2fYWGc57N21sN4nZthjRsE/z0sIl'
    'ee7t1U6A2mcdpB+yqnt/q/21zXfu2Ot6PgMjZpj1yWt1/xsmEuJZ3VLuVZw57c+r5edKU80rTa5NNrfIN0vkU/w3cGmnuA7WT46Z'
    'ib2BKW7YNC9VIhg+f1r3dRF9mMKHCvBrNw+OdVsR9BtG6mi6Y5iHDzoTxfExjYvOMnUBvQ4wtNC7ZX98qMgQaHkoU3xWbmkRu7Lx'
    'gL+vR6ZImcdF2LG19gN3LsXn6+6N+oQ3bITxRw02Iox65uvavNRmRmx9Gk3Qca63N94Qsj58O+aXdctlZx+Vh9wTZPxVD2XFZF1x'
    '2QfBWtrOx4UI4yOm8ZPRxywfYUee5zOMVZGTn3grHG0Dk4p11DVSKqcRgPY6WXTG0+SW4HgVDx7i4YY2WnV71o7/hnU2YkeVN5FF'
    'N14U7Pcy1Dt4vncN5gP9PO7b4HVoQX1Q1yrOGNhPh4RZWCL2uBpBgBUtNRJNI+PNpUorqB5VixUqd2rmB245u26vhGUXbzHr47mw'
    'yWnmfKuuWaUe3OU4kyF5EuqSX/cCjhTcUPzX5fvhj5pA2yK3k2/Zo92dEyQiEx5alcFjMndJ5FFOnmYpNFlF3QLvZqAVYGOZzW+P'
    'L2/j3wSWd4gwNLIv0iPG5zhAGbXmsl1anmlwCNxHhdUmF1YJ4CHRvjV2+TQjjtSi0ChZhmlkLsxIej7zfigYny80QVM+J2PXvQ8Z'
    'jG2INQPClLrsy9ijrh1Nyc40RTvFe46ziyQ10N6llk5EpzPYA5ODJexZQKJFUdY5Wsm0mJ25PMsZvAuzHezJx1lmSEIig8n7U/XH'
    '64F2+EO3ndYTZkVjkiEg4/UTlmN/hL+ZGZrxeLJeHz95/vvfPPkdoCnKF+kRy7v85/+h4YkMzPJ231XuKha+vzdOGA+xd3OV37z/'
    '9aellq9zLXG60vCExlpMPK6P4SIF8YeLOcgnAQzMdTM2XGMvn6Bgdb8C6uSxSPlK3fg648erBfP4GKAOWOUCJgV6awqGMnHSGWUj'
    'PHCaa6xpqZmati5DNbDSA6SuiOxjCpNktLFlag+k/349IzMMU1jMNuCQ7Wt4bTcC4CG9aBn2Sf+cU3QeqrP3XsAqKoud0hAbevHI'
    '96iVBlRfQGopSibnfSsv3xTFsj9jj5y6WXPG4l5CJCfHtDHcS4w0xiBmqyNfGz3U8fOYGAbuO6Xd69NiWcjRCeyEvIwy5zFMrU79'
    'o0Wzc0/jLHEXoLHYBSxejjQopFaUWk3aqrc0Z+5e8u0gednH40zZkYHnsHDamPjmt43HtEjZM3xShGqPBd4mIHu8zFqDB4N/Di7F'
    'MTop6lG6GAv9TPLio8xPZahcrHH3Yt2TtaoMfFwZuLzz7TVd1D7C4NIMSdHAz2gjqiKXebm190COC2QngPfZpnA4s9hgysqBVDXT'
    'ajERY/iNVq/Hjrct3bKPbSMV5dKa9039NuQ4edQH7GwTXo8aNAwJynXcm4zoA8QrAZ3HeuLQXnyb2REK2ETLFc6AKfwnySTL4H1l'
    'ci/c9DvMxwBJy0kPr+btI8v1csHHuFFqgo4H7uATZIgm9azdqe0j5266W7tfbek4YvyAn0mg9D2Z+mkXBjid1LSi94qskrN8aj65'
    'uvnuvX98LofnK/LTPfV87xE40n+MW72Oz7HfKAsSIhc5aF2QmwcQ684zBBgB2miZEdk4R/I/z1wk3atHG2XvcdoqmApEA2LwrUrn'
    'iC+hXzIjMkVs/9Sws1ZlQFIRnv1jStAg1CS4f10w53k5iA1E8vQDOIz6+cCkLR6vOdl1TjYnF0YTkZddufEedBl6+eJefpNdirqj'
    'CErx8XFmIfbaRNWzs5opxR3Wy0L+lVal62ZHAZD0mZr2L1eaYYzzAgXskw+FUMbZSAQj+Xh6OKrNCSmhbW/U7MoytgEaL9vtyGcN'
    'I8IwuXuXAmUjGUE++TWWqy/LDACBiUJTm/PXT9lb3BkdLRcUZXuP5EdPm4/K0/yYom/vAL/o4TPt0uQZmTUn9Ozg5rsGnrlaBm9Z'
    '6UzV3oxm+r806CkvxOxThimQCObNDXAv0IYxhy5DJZjR+zJ86n16JVKH1SnAjzYu6tyRR7SMwRbirvALf4PaWltb4ZOlpcxCfNlN'
    'zxZpRcHN2+4rKV21fex3nasE30tUrSsyoxFgPwm3zJDipYcgVCQ2c2Y3u7Unz+66a83Js0nLZ3Ng9bhAr8p4f/WdR1Sv3hAFpuND'
    'vk+Z/gnT1FDT4oxO4x15GnYk2vcitDpGRallqzXoFXt0zW0aeLVB6PMjrYnAoUPhF3VYGsId72h1mIU5LnHHiV6nXpH7ZLmsGuW6'
    'BN4lceITlxG9W71JH+te8p5/wDDbj72deMfV/OMwqfg8k9vJr7bl8sBy/U8bDIdc5bTKVdrH1HMLd+2oPtpALv2b60Sw7UVRLijY'
    '9GkL51NbxKBrlDXe51u3UBbDN5q0pUdrP7fi78AmS6dIKselRke/2o7ISjESeWj3DSyeMrhweP8YSVeuBAmuBeW2ArC46aZ4mV1A'
    'NlQuTFhTb8WKOXT8DWQIbLpbb+lw6zBNctjTRZ2kiPBYCscdpwuntWsUJIOslgo+exv8UUPl1CKTH2teyHJFq7tIXSI8Kw5my/yL'
    'VPGQ0fX9snrEcraAeNpt78cT7xRUWouoZRFFYMBU8HryGgCS9dQT1mFwLm2VlBO2QCTyC/dkWAHnbhTCPbW8zmy1H3Z3jQpwtyNP'
    'XKZ9zV2f+1WjjW+3ty2XqE5uQ/MtqTmovkswHSfT4kKlftp76mYd4iDxxICgDRHOAVQoShNsM0wrxS1Z6uMsBU4+RMNzp01acDHN'
    'PN5MwHA+pGuWqKMkIgiBz624x45VVZX/vEuuEHjprn/CtR1SwzvaR52Y+NtXzx89ePmKiHeirkGC7CHI/vWU+BjCRAya50V6ci7C'
    'Zg4ZtCdKX+/J8bEsvLZ+nn4QNWmK+OEhPF+nMEavRINlQ1WdtOWT5SxFm99m5epDvioRxl+VOw+OMtQ6l1kYsgLIUE2aQ1QBWQaT'
    'YqemTqhEYQ4vhLEMTLQAswh3mRaCpD4oWaTFBmD4eJryCWJ6uqIbTvesVt4QkoDCMCeIelSdLS6yobjBXJaAbe4qbVRr5SxRIsda'
    'YLGfWCvV+z6yeJwcDeB7qJ8qB2uzePSEg3SK85yM+CU10Ejtj0HrZWQDfAgBc/FHBM5Oniq3tnU5lMdiRRAkiD/kuC8O6J/WYpeL'
    'rPK3Z9zKqpsA5UEVxwq7XhtqudOvx5fmYl/Gqpls28gSp4j4g30q+4AsMCjiGi/mGlF/6rcz5So/hkqMOrItXPhx0cp9//9hld91'
    'sUrAj067Hvtlp2z9JgMNNmrh1uCjai5NisUi2uDRqIImAIaiKRxHUMQqcnVJ7lFTE8xx4XqpvC6MNeYmEj1ilS4ICe3v6VadEtYZ'
    'tuev1Z9U0XEb5tnjJw8OaKAz/h4x75g9y2+Ut70oFmp6BIoIf7zOirl6tl4j1oTX/hHBqvAGwKjn2E6WGqKOqsV8se5N7tWtulGo'
    'slkHsbmu4g548prDl6n85Gov9H7MpqyNsCxqcRw9VmJaoiSTRhGyspAOCMWyAJA0nSbQ7VHRUmiNHpZrnTOnFuvl7esTzZtgKiMo'
    'CEuKNKJ2H0zV9zJCjS7jvzKmA0h6+wklSYA05P2eGYt6gyvNb6D/kZh8M5UrpMNqL85bscznN+8/JePC2O6N74/TMj8q4b0w2Mrk'
    'W8NmAbwfMDyH2EjwPMEpM8Qz50BONKmEj46S5/CkIT5bM+J8GLYO+C9/lrHuRhf2MXbL+0x1LNDpNIGOwc9IseM3vEegsUZJqxvt'
    'NZKJ7hrUBkefuMyWQAKkNWYOeZHJL/7doSmc0u4rGgJ7Sg6ywIEaxvcPIhB6ThD7k3HmR3IqppdDxZe5VFQtsEzIPzZrZnW7dzae'
    '3OfOvHcHP0fv2ynvCZ2ulkzm5ESbDhPrMPHuWziciusV5AWEkaki+imcvuLI0nvLoXp6nKTEQ3Ii4nkm2uUaiuFX0Jx0K/oWNz4F'
    'CGFHpo6kxoR2k2mBDYGNfLFI5yU2lUGncW11MmjodLMR/EY4obUBTIk7FlmQW0BDi6Mp4r2medKhsRtbLNW+whtDB8rc6zUUud5v'
    'i6lwziIre2v1ORsfMTwr41dOdu5N8WsdWwPtKJDvg8nErPNHp+10O6b81kK4P7qtF3QFRwzDmCgP07GRZIIvNhwCvrC0aoBfQMfV'
    'riEblv5DQMHCl8EihfWRhLU4hI7OaGaU9I2SoRPNjGE8Y6lDcA3AxUpHWvOVzGfQRUob+Bnkd1Q6dEPaa1BZxSNbIzff2NkUejI9'
    'vaE/EfuDdjradPAtlEP+7LTCDvIxma6FgF63LjjTTECVM62yGJZU86CL5nrCKCFii5yPJzhHA3Z1xJR5dEony1NRH7ia6wgrHo8j'
    'LfVbpWA05D31IezWyF1kmNV0ggy7tOLkWsP+XsI/5pRseVCTb0T6Pjq7yMFA6B9z1ZmIvlJMWbtSw2EW8rXj4qLC8hbFCebZf6Kr'
    'YbyD2fj6k/r28ln/26F3AgqlMMwA3X5r/ZxG5G5uNg0yCA/BzQss2N+plEHjg3nxbOQ2h8Ay1ugg+XbptTZvGtRenTOvPBk5sCDn'
    'WvohAnjGlRJR5z2DkVu27qfIr+w46vE0XaIs53nVv6lOa4+eB30yqkXnts1L1cFY+iza8eNRuuzfvkttECAcVQ4QNmaDCVSU6lM6'
    'uXXHioa7Osr6/VT08EG3JzaJb6TxDRkb8IGH0Vg8MpH5x8OT8ub4WXr0P/nUVlcZp3R6ffUh/fSQCavlTGhIafA4XN+Iuzk1pMrf'
    '/DsYQNXs3ob0RbzT9x0/axf1ZtsxHfbH/T3ZIDU2+uvCSHzd6TtM6ny0hH0q0DA10A0Z+aBq33JESHEB+zmcMa2hMfuNFqhj4IWY'
    'YdWEV7PR1S1xhM9wsxafDbrdCy2nSE7u+WJt6we+4Q8OZfjC3shoVIRdjgAB0yVlqKtduhr4XvC8lpPSDtBlYFz0feuQug4Sx2gZ'
    'gnYKrcV/grLrnDWH1xwHD12YhwIOd/VASPzJIpVfY9ZJppXXymFpsJybxEjgn1EqX3tUYCeU9tFkp3x7/eD4Jjo41sUoDKJT5Zu1'
    'p4qcIYeqTNjxsaPHR9s5UQ8hGSVRWK5ZzrB00CtTDaVZe3R4ADNQ9oZnSO0ksBOgcSY05b/1J8010mEVc88fC9cHiIBHLJb9/sdh'
    'clk7OC5jHn87uvExju2xsLrwdiWRmPMrk42Mu1ts45OSm4z5X8yWtYhMrVd9q54/8ZBaODiN8tUPqISBbXYCdR0DXxSKxFjB+onx'
    'iDkfXiK93tpQOSs876/x7NFoZF6Y9c6SQr0lgybLfjVzgWnE+5hnU+jiIi2TYfin1YwjV+ICfcajEQb6UTmXPD6lTewLdMO4Z+gD'
    'sqdL5X9Hq0WJYGLd44h9Ko5dwQFn0SAMhSiHr3ytwCD8V1nHwTw9ymwog242Dugxtv/5T//l5z/915//9M+iWjrlYoGoJYZawVWu'
    'JphQ01B/aTS0fn15ZE+quZVQrzA0xIyc5pIddU0I3YxYfNUzCMuSc0Ra4WTq1uhHaz2IGXXk7PDCpevemLZjsqqwXXBh7Xv6Vf49'
    'bPJfglTWFi87ny9hsAI2KQKDJwAfOSys9IdZQ5sLOKx0hNEUMycJxIz8Gr5KL1bLrECE96F6/UHgMI6bbBCCUPNihBiE9bdaWBct'
    'TRF38+CKZwqueAZ5Xf4htmJtKHc5lEp80F7lz1AMEDL85lFDnjHXDF6rtZauJv8k0S01qF6U+H4PI2hasjTmzPgFvIEdArVr99X4'
    'Bzb6Qha5sZcaDov8p5/SDq4phMnbpE2HojrOaM5URqSisNUrjbjP158suO7Km9dqrBLRerf+fZBtZArRD10WQGbt5J+YIhbj86yI'
    'RYrhlvQSqKGPjRJalNUhYckWmH3EA9CyRlRXuWCsLhjhBxFb40jV7uvGCwcu39kuoi4tiTkmDMW3xeZMej//t39masXPf/5PvatE'
    'F32S/KvZuJzvJtXHSCwtD/3Az6ja+xrEGL3TafrGLXTVB9ewGZdD1NJlq5RU7byTDXVKUrbdLEIz2qXtzYMDtdHFT4qoKitXqYp6'
    '3e71EyZiT8sq1HY1vfTLC3cSdhkZ0exztvKXB5k8kbef/nHlEiGimJP2/V3pnYZpvJm7PQtduV0ObhA/gHbG0lDZW0Uj5sdIS5ZL'
    'llNwMtX+Ci3Tpyim8pfseGkVDXid2ZO14DXpD//PqfpZMYohAMtEzTxaFGXgACoi6fGqtnOuAnyFfo/b2LURcafVpqsG+MEamUXL'
    'ze+5IBRISH1f2na9ENOpjjECZC+c59WVH7Ccgc7nDtuiWoEL4kElN3ssJoFBvOGr3bUr1bXBXT+k3ktZDi6+B7bTMWptCku4JC0c'
    '5YujaUYTRjzGzaUdvmHNYCrMRr0QrJG9J5PcPjuVR96i/3eDFnWszuZYV7pV1AlhwmsyK0gkICgkWKAvS7EILPe0Ht156m/zQcZq'
    '4cmhhig3MeZf6iCHjEtGxd2OqOOGTAaqvrsr/9yTf7+RHwHxukMzda/VkrAfZQFZLLu/LOTf2/hrkPxCOryT3NXa3CkrZeP+Je9f'
    'hvsaSqX/Y/RNdsFvnUdvq86Mq9Pt46R9te55VK3bKnW7kGlfrnselesGwNMEhQq3ATOk4MTbSFIIcY7BlJq40sYYnXyJp5bm8bKW'
    'R1BFUW5SO1t+ZGV3xuHFx8oGB4iJgYPKGfTSOhLuDAyr3lfWc4dtE6xZNGtybmbNglEqH9WehJGGgvRBSor0JVGE9BtCyqVGVkCT'
    'NsZblFmEQt0WLjFq82hG0YlwZdTZFG0CLTKPXm8/YfhVcrhMI3i9ZVGo516L6ui5sEMMKuR1DZkCLP+cCrFo+jGmnEZRSsP5EUND'
    '1thQdYJkst++hYnm3Tt1HxbKMVksNj6TVCQd3/9qmZ6UrumSJ69WbzIv3x2TUhFXVDIcxZ4fX9KYQ7zR9GSdeTWeYmPzF9XVbCwi'
    'QcQ/g5/PqpyZi8P1rLLxLi48awqSN9o4BBI2jPwHhvqgsazWQUvAc8wU45i43rNZcpAf5dNLUSwWq7nIMwqWivRHlDUtRz3Lsw7S'
    'qo/UQwXWR8X5OQYliig8+QSH9gEYR6dN4fa7SAiuFFBpDSPs+n6u5iOsFOegHtDbahPcikmgJbF4ZgXPYCDUnwFp6d7b/3D/3S/u'
    'E24J8D+W51tjcS9gU0rpRu6QnJ+KLv1FgvOnpCYfQDp+nJVyXB4tc0WMeYSVdX+/q4vWeOD7Qg7EebGk+Dy02Y0E7k8VERtPPFwt'
    'ctHklsXFTCO7o0Bv3H9qMAVIBJxnEx1GMZUdjlpD2ULfdF1AOMe6mqXJ84I3nlz+IT3+gyxQ+oe//M8zgJ6986N9nlO2nwHzHxiC'
    'OgyhPbhQyyJHxlzvsJBxl+eamLyYBShhG4/HvWueF19/8oABtBZYOAo4009FYVgJ8FaJfD6dqiqwCPpCqIxGzoF4s9Cw3kfLU2gn'
    '2rC0PA/UZMaGWPoHJQ2unJ0hC1YBDbFr1zsqvLrST26ROeHk23Z2DmVPFQOFP9gig6rOB6P8cihDEEJw4lxnUMBnTprmgBe83GpB'
    'OKZBqvGEfEmHdsOh7KlNib+vNo0A+LBde24z8bLKME2C25PeKMiVIqKhrYppev1MrvXv2s3t0fYvwRBR+ua30qiNO7ZZ/KIMl81O'
    'ES6+VQTRP6o1k9bbFnQdaFjgIjrBBvCwy+App+syHZd9+947tiLy83ZydwBMz9H2dzgn2fL0UhhU3+bstmv7ceiEXH/pEo/KRLjX'
    'hzzcOl8+SM3Y4FmyAyxx0dRxBFX6gfZKIPsAWSmWMXnzQZuUyXpRbkdNfQyvN4fjQY3GjSxwJleyxgmgOVTsOTbw9EZkcoct4UHw'
    'M8tLCFBJf4DVMOBbgSiEuNZczn34ZmE6JDK/1rxQKHcMGLDBHrwkkvO+/mS13t63uFv0uxXNri3+l5qMJkHBmBL7xkXCLIWTH52m'
    'Js5xzXy0O8ekZ7EGDe80BsACTAQ+cTwslGDKy7YaTEBGKkkSAHrIzYOWHluw2HsHeRvzhnBOh9w7owdvdGzfJSWb1ElSRp0AIzsK'
    'd96KCZQgPc4KChJtXXrnt9dJVUAYnByAOkxrYceNwC9TAmhfavEOuUQ275Gv+XiWsVPIIQhB7xtnywsgGtCoVYt6fyQHxiUBqQoL'
    'x1eUb2G1fQ2uE4JAcmy6XFIkdzoHrk4nvJR9BIwTV2+mQZG6g1SBtZpaRAczw7uRd00bi2LV1wSkf7OTVMLiW2LSgZSm+lFaLoOD'
    '+Ju1ch5xNZHkpXLeU6xCRlHmUTrPl+lUzZ2Kr4zfT4tiQgHsYA6YbovueSYtL11oz3rTOevNDyLDmnYUm9RsFFVFG5/30Ijkq/Fr'
    'fKP/AR86/kAmnvLKBmPkWxTbJoTy+EgZ2ZX60sgkqxe8pl7XyB9V/C+BweI9nQ+ps+O36x3Z+FKqyXS/aMnPIO5EIpYGYMAb0/EG'
    'JYUy+cMKTk2Ix6vxbe4HGvBOciZVVDRhBsu66VmN3QzRiHxNBD/f/9jePFkpaHQWomit4i6wXCait2UK9WVYey4NwWl1bugAhyod'
    'G+ZkI95joV5hH7/9hM7Bq1jG65Soupwrjuquc6IctXhA1so5tfcYvV/3mg+11xgwxWd5XZQTNJ2mKu7D1lJXE7/564WTfI6vNHao'
    '1FwvcUZvly81PK7Ofo2PYCdDHNuIKMNoRgk/3byqVHxELMiX6jaxt8b+ktYwiWiwg+vVGyZMPFgti9vLfIIzZxj0F+hdJ0yzl9fH'
    'IQ8nU9mlpZ4avEn9X8gfIchRZ8eIXkLMGvLEBi6SzQkt2UeZp+mlQpzzZL5IZ1pyZZaEpBvdsbeoBEKC1fA6h5kXu3832l8WFZyl'
    'xxU7VDxrg6b/wFZ80Ll90OE6F2ccMqGGY29hbvcoGKgaMBxT1CV0b8DY9EUhDziVKT+UGd9MIXE9Nnce+khW8/btNsZdHGOWThid'
    'ZJtbpwPGKGziZUb5pRy5D4jwfp0lw7WPrHLE3zIkMC3q4sM5kdYP7dEK+skGpr1PtMW/h7vh7rfbu9Lg0jc4KkrX4Ds0+IdtBUlt'
    '7uNA1rmCFFjlIyIRMCoUCKTugFa+j09y5geUR8JWXi27DlYkWjh5P+GbYLgpsyloXg2OTC+kZqIypbfKjpL6Rj4+HtZHkU9QUQZJ'
    'lwQ8ZfRpeTZaHyTmQMCZeE3FQd9d0iV7AaHXbWghFE3JPM14ZiMpruRpeLRaQPWEArdcpLCFde1Vt9xhf1U0Cf2W3TYtXW85NV3/'
    'CtnX67fEkq2hXMdX8ck7k4jam2GPKozHG+ZLPTXoavGCZfW+OnK/2yRFH/5n0mbhajBb2g0Xqh8uZAhfW8YxLs5NgdQVbbOJIQzE'
    'cHFaTF3ItacDH3TzawpsPjzH6xAvKFFcuQEaeAejxH3kDo1RlkxpGUND+pQvufNh9Zs7Zfv9xrlpDf7d6i7uZNqPi/77r0pmGMsQ'
    '1Y17BPft6wfPnxwePnn7q3fqxL2GvLieTep56jW4LyagRoyBw/iNIgP8t+9YrZdAdccPCyZyHENDyo/w6wCRHAjXl5u5HP/8dXCa'
    'zqHPHD/Np9PY1HP8RgTe5VoyDS4swEorRTykVsl3W4Yjras2CL304BYbcQwkTKqvSiElxqMyuSWFAzQq8hteb9F1T7iUSn5IpFRT'
    'VGOQrv8GyjvCy2doNB0lD9VtOLGBk9MFVeNhFD8arj4z5er/Nh3bWvc2S7ecjbA4PiYE1X9G9pH8jWqC9osrwZ9Ay23Q+GuzTHwx'
    'hXfbIPMHk0lMi/kBaxx+lb8hwtf1RBnxTjOg2CkXmyTtA37+j/9d457g/Ybe4t0Z0BjPUxp4lgX5YP9l4TuUS+Bi+8mBs1yOBhsy'
    'Wyq5HNC5V7Vdt7YtcKC6/UrAFhWQ82uO1/qxypkcbEIW+flJCxsTUgmZUBfpZYcAKUfcNJ2X2d8iBaDFPfZ09Yec0B2L9Cxd6rWD'
    'ZfK9EMFM0TvyWbpcjQu9IcxEiD7vddmIYFmjC6YeXuAG1a78udtO9TtRmTc5WhQX0l8IpR3G0RZ+qlR6xLupF8rkVkw6OEcR1L46'
    'H8NIkk5OMudCW83sqU144lM1GxJYLcpZp3JX+ByKXbPDTiB6oqY4oTgQaKCheWCACoIQ23xcWIKFzm7i7fJzXXde6fXI32UtWeW5'
    'Qa1HNouT1kBaffR9hz9mXW+DQA4B1fSzI/cD4VRykhSOKhp68zi4Ts+kBBxIyMnE4UoXKtE/NLxi3n1mKV1c+7Vxbsvi5GSaVVCE'
    'w9fx+XqYm170WVB83o21vybEavPVr3u6cPZrrjdUlL+G+P5cOrpWYreUEzX5eBSAQXQO+ZhV7nx/GpmwTmjMHcMvgaNhSVwLupdL'
    'rSYsDWfQQzeWgx7AfUpU/Ei2x8thfnV6p8GbaNKn8QZvh50WxdlnyjNxeHglN/Csgdm9iWgztck3EV04ynzvJifr5ju79mHvpk4b'
    'KjdtKAPxq4W24lA+vepH105ZKX08HaegoxSYUtYpff8vY8bjeko17kXYP6GqZ5NbtxQEkP6st/nkHYMAiCwjZ2l3CLIQ205H3LJF'
    'DrTZXx75cG0GyTn3WVtwujOf1qPMVUGledVCMmrOrnjfUaCCDbaZEahePOBs4497uQufz+9vsu1cUDthMF0JakubLJ2OvCxCZHqv'
    '3A1SAW6aA/FSx0DNKeYeDu7LMRDzGNKa5J9yiPWj9rydRDMiIAp4OBG89jNMrKSW9ihY1kYgDOA18dIdp0gnDi73jYdRvGWAuE0w'
    '3M8OBulmMySkmM3IO8hjugLsbEqYxlYJDSbrmaLJVEGQoVZNR0qp/KlQ0PxJbqE/Dfq9EWW3YBIikRlbcMCqTIkmmrXxGh6DCF73'
    'AsGfsjlexJBcQ6CFgfkx1rQ7o32TTYK8XcYcEKcAcmyJkyidhi9RF7gvP2EGUuKTsWTLagZdTHcbegGsuzdVqm9ykgtDhCmcxV/W'
    'ZasyNz5CY6mleqw78kg6OsGdp5gmIVZ44aa4W8sYdqu9uIsff11xW2RZI4epShdo8gV0EfUcYslBHMFgvQERPBD+6PvB4ZTCajhz'
    'xkNd/ynfqcEvic/9qSTo1hJ4XTL149i7VvMz48pySWCj5aayjS40Z+yahUZxMg2Kh0HgczHW6oJKXuKd10FjUUsP3vkNAzDWuXCM'
    'RyK+r2B8XzN++m0AKya+79u63FGVYJ6mq+lSfawvZIOvFi4i901+dIrglPIoVbjNgywvz0FLFjsrj7ztHZai/Z/nzX5/wG4vszSx'
    '99ZloadCRBMKSdLTuyaGUFPw8Q0CCnIsAClV68d/ZGrJJf+rjjdnh7Xyv+fkvTymFzvJm1evDn//9Nnz5xBAJqgVXty6FSfIxNOr'
    'iNZlG3YyEYkHHkrqqAJ8bLjHRx72eLwb97tkHRvpuFpn6CgUGVoGxfCqIrK1mHvA+jT+5eNc9uIDfHqbFzFmMM/WCDTDYJwjUYcT'
    'IcpMpOVlzogOjSrehOG4Hp0xi7wLsX4Wo1KBr0GkHiOtToR4LEzsjysiBMkuY+zlxknC0GN3yKNbQ3YbVo/ak/SZtj2pU+CNHC3c'
    'qyXVNx7MoM7eKovazecia0KtA08EvWvdJpVZqWXmVr67xuoIfxoV7ms/22TnEi15naqhkkwtRLMvZPLDDAGLE/cGEMrAyz8cx79Q'
    'APrR4htSF+qZ+vjVvLQSe1rQEqehBq4W+kfYD5ueXN5o5ObEmYz83+sLBbTTgAFZhzPEUGJZFKw19QSFkEc6e7UlfeKiGTvkFL3f'
    'wUxeVa0r2tarR5Yb4NBsKSuC57Wv0mp6/940v8/QYTPGa8Dy65e/Hlg5SroG0sXZkGUpi+SXf/lzAo/JvTvypPO0oxOyKYOh1QBk'
    'efJHYfvo4ddFcSIT8bg4Eub5Qroj7jrcD1MssHrEqMAyUlizcnx8Kd91744Md50XwG9JN3nrg3TpEM+i1o3QLRkmCjHF8Z3rosgP'
    'RSVdvwO5ZOl8zpZayAlTyyrIctyT150XxSwKqcaCyrwA2tGMBLoqlAPl2dH1M6LjWj8ZS21Tm4Kbv1NAZMT/ldnyZjQPiivZHab8'
    'gPlkFvgmH7GQ/mHW34kDNIz+1iHNtmHY4P66MGXnyy9mDSoNG+fgVBb+aLUsm/Hr40L+Olf+yPRIXoXa393dehhshqX7QrIMwA80'
    'HUKlibDKtvVEgGElpoDR14jVZjj/zKuNWmqEQffTYklQOh/EvCxOGMgSAp89ojskdXS+h/zn+wGN3WlgLCxXjuZsI0Q7j0vIcVyH'
    '9mlRLeCt4uyweGPJdIONC3BW8wMrSX5RHBliCV9nzATvrumhxpLttloUwXYiZI3kjT7uyJ+nQlDfQxnxRenl01CFta+pib5IRfj+'
    'qE0e1zggnPxemM23+Tv39Syyh/CnxaBafg6yi16vNF3NAFDb0tZuWPkBldiHrg6NbO4dkstBJoMe2ta3PE2+xcnuyjx4R4XzNdXh'
    'feneYXKwhE4jX10vEV8pHtdSVqegLsRhWykyX7bZB81V5hHWCqPSPv4mLconYU15f4Q454+vjnk37phB971BreQg+yCYKurPu30p'
    '9DXXsno7iX8LKX47btfjht2B2FttdRetHjKxg6z8RZxFIALs//5fShRffzpLbiV3r7A/tY8yIALq94VcECaHV17zjbzmrvS/Pbh6'
    'DxAC3vXlmGUIKHOifw00ldlTU63vwfpZsm8J8xLN68NUNHorb6aWvL2k35y0bXn/3e1tZLqd+bG2fJythX7WILmTxLMykCd7fxe/'
    '/RDnU/uq8uiKmj44qhDXFhsJc602YRLzYKQF4Q5fPHe9pax6R4uv+7vPcjy9ynA6nqZ+GT+OCy3PvxZ9qva83Pdl+vJZ5RPoow0P'
    'P0YFvO7bD1OUegu3c12bqMWB1qqvTRF4wm6tySQvkbM1iTeptXjycblI2+bAVvb9PTscaVkW9rt3006tm/cp0tpfIjmy3f1me2Fl'
    'N+O4Ut/0vW3IOnG1vlUPHJTO8KlDoSO/MBabq/YB+8SXXOVdzRd6k4l6jHBEZU/KiJOXiml6RI3tEqLTxJ3Vqt+khvuczi4vUHai'
    'RAAWuCRCKRA4uDo6G8kbZiwt3c2zgqSA1W/99t5zJlshlck3iLkEYnhwI/eb9ebzDMG/J8VNzAM/d9eNJVr6LSOQQh2KW5We/QOq'
    '+ezVnpb3Pi5Cvdt0jIRnpJVZkljPrwCfC0eHOtL7vfkiP08XCMoJowgVv+J3EYXZTsj2aq7+fNWjek/nmN/EqrfoGjHYte+3oO6W'
    'JdI53a1OAHYy0lMTUS8N4CCyTomMIqdAd+m+3iiUoRtUi9S52o9xnbqIzatmQgik6E+CTVu2yeBzBhJ14iuRra+Z51tUS1vtd9Sk'
    '2l/TV8I95wslwn7ginftmEK0mmv6BHey1d/0c0GD8CAJv/usZyXiTmiSGckcZIBIpvjH65Bv90cgFCdnPReKCoJGkCU5SAJ8ybSe'
    'ugoGVoTMlAAle0T5ldrZoeVeV+sp69UgTOPtjfJhJmHS4CU/d6PGjnjN/4NjuZhOo8/wiEdy9Djm4sx61oyFmnpDIpO6Jvhdub3r'
    'y+JWzzIwXNlyow+kOPSMrdTVRlvsrjkPeYayG2esjd5pJ2T1nacUcD4lXW20Rf2UbbyT3XSexVvax1VEcG72WT07cMrKX5zAeEH9'
    'Q43ze71s0DKT10kOayYkPvsm4eBTCYMaVr1UWzlPZ7XRve29FMV1i6XF5EH++HWBfJEtrTK2gK9iq/fuLT46T/4u+eU7CHjJPUZ/'
    '3j9cXLKAJlJ5mYdbqVkVgRXjgBJtVp/q6fCaSkSHkFObZT3b6+zcH4HVVs2zoNZL4PyNZ+tVyO04+xsfC1c3oL7BhvJBlHTjL8NE'
    'S9cJ0zqk1UP4D1Os6aOH3T9OiE2V3SCrTdPqEZVZZqMb/UrFcy1033dVgv+I+nEPZvKRaPF0wWKAvllUJHgeyI0347rUeKfyucrZ'
    'HP6QL+Yfro45fntYQdjajUOOKBtFXDCq4agvCTHi9rctcYiUhVkckNbudq+gqwo2vE3x8vDsSCEGGQ2CXAZNpsOdasnIT8m8vn+N'
    'a5DhhMLdQgMd+HhDIpbI20WLXwOhh1cuRmb7upeUxJmTiVDAORiA9N61Y5q37ML5dZWw22qEW3FsHcDt5FdWJPtq0Feq/VFFaSXM'
    'PHJi1ep/llpRT5F/V5bTrGN0hRwWCFeagqsQjeyMAYKyQngNnOlWDPAi1VINKOtbjJL+D4TdnU2IpSvH+gXiiGWmL0eDqLTho1cv'
    'D9+8eo7qhj0Ar9EzDzFlmNifGpbk/yTCs/+LITHDxPkv4ui6ZKQJPb1qbd0goET2qIKFWiMxbmgqLoSRIQzY+Bp4M9/Ix/TeOeuf'
    '2oq5jarS4whBKH3w9M/lXvGkeGHy2pKoKl+lbMIyrbT+AgYkygMMMiBXfOgTtOyibxgQ/awjISBsv2wSjQYG1lKHA5m+W2ANRbR1'
    'sJiu1odq7KE4q0hjXAseLEHbky0YzYY8gCss/cpiMt1FXvdH55rshYf4FD9ntym6O+XKFQAfMgIZIxloKftIOBVpt8Xa+7ezaDqT'
    'bZdNMTrummZF+AI7BSA7Z5oyQaQqgqU8k5WR6XiF8Kph8q+/VIezyuqdZzXvd5hE3cj+lopji81XG1bNvnVbr7eIM/nGCTrCFOiL'
    'kR+ZKtvZ6Gi1QMDIIZnPaDxdUWlyIrMneCcWVyltt2JoV8nxVgK4fMAzuHfT2LX5u5td3m50ScEx6lJdbJkLGuroOlLFmIhrUkpT'
    'h8tNgcuHrDBTkVa9YgD5xhHvOBY/HV2sdanownpP9sib9zQlwhazny0WAzOKyE9l9YD4E2Y2LU6eiFC4wA2ZCu/IQie91qLIf2+7'
    'ZN0+jPmBGqFyw1FzX2zS9bhF4haeFC2SwkJGqxSiuhr0hfWQuT/OF+f9m1rslt46+6j9f5r904xlK3GVMTAZZdDLKoBROp+Pkt+Z'
    'i12dc67YbSie6wGl95u+wdFN7MsKjVe+SS2qDWK+ERckyuwoD4flW2fpfBdXzq6738Ze7UOFFoqxSjU9v/vivRE8gt5NocXmasPv'
    '7NyMu9I7jiAgNXoDzCy7sJAoNwE37vxCIZcUk0nnNrrwizuQyrT08WIFcnISmoax1GHALuGf117ihXZB48RfmFmQpcNdu4FAQBa3'
    'erOKBFndStH1rQq/PDEfWU9huG47GC644lQmaG/vGGurw621MyGLu70qK8bUE8ZyoCiC8us5JEc6R3XgZjaScf/bg1cv4akps/6a'
    'ERl7Jj5qqZGBA/Oyatpw/lPWL6vDwO39/eCG5bha8TEGjIj9KcNp5fCpcfQiFMFHSQRgET1oSJdaCmqXi7TISjkBDyNZQb81vt76'
    'iR0nGobrF5grlq4QPzdBEBNcxYO6y3v3hrckhpfGdSvrPeBicAvf8g+9G1R2XbjhZF9nJY9QZqg1iegQxkDQvq7Xbk3yxfISbHYK'
    'zhd2Ht9snm+ZDr5unJ3kMyK3ARJf7s1l/obwdVBRMq1pZdFjxOOLTPkM57kxLdLJA0QH9211TbA6Ty/H2YPy7E2GAByR0+9+x+gr'
    'lfHpK/GPsrLsaYqaRwiTnS0ZFZNeGrihorzqns/LG/fulEeLfL68L78gK+Lf0+X59P6N/wPaNCCt'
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
VERSION = '2026.12.07.1338'        # build.py stamps each build with its date and time, e.g. 2026.10.19.1534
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
