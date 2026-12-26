"""Language for local prompts and progress, independent of guide content."""
import os
import sys

def english():
    pref=os.getenv('GO7_UI_LANGUAGE')
    if pref in ('ru','en'):
        return pref=='en'
    # Parse this one option before argparse builds the localized help.
    for i,token in enumerate(sys.argv[1:],1):
        if token=='--language' and i+1<len(sys.argv):
            return sys.argv[i+1]=='en'
        if token.startswith('--language='):
            return token=='--language=en'
    return not os.getenv('LANG','ru').lower().startswith('ru')

def ui(ru,en):
    return en if english() else ru
