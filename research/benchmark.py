from pathlib import Path
from collections import Counter
from time import perf_counter as now
import subprocess,tempfile,re
import tree_sitter as ts,tree_sitter_kotlin as kt
root=Path('tolgee').resolve()
def git(*args,cwd=root):
    return subprocess.check_output(['git',*args],cwd=cwd).decode()
lang=ts.Language(kt.language())
parser=ts.Parser(lang)
query=lang.query('(function_declaration name: (identifier) @fn)')
cache=set()
names,qualified,stats=Counter(),Counter(),Counter()
calls=[]
def visit(folder,base=False):
    start=now()
    listing=git('ls-tree','-rz','HEAD',cwd=folder)
    items=[x.split('\t',1) for x in listing.split('\0') if x.endswith('.kt')]
    scan=now()
    n=lines=errors=0
    for meta,path in items:
        oid=meta.split()[-1]
        if oid in cache:continue
        cache.add(oid)
        data=(folder/path).read_bytes()
        tree=parser.parse(data)
        funcs=query.captures(tree.root_node).get('fn',[])
        errors+=tree.root_node.has_error
        n+=1
        lines+=data.count(b'\n')
        if not base:continue
        s=data.decode()
        main='/src/main/' in path
        stats['main' if main else 'other']+=data.count(b'\n')
        if not main:continue
        stats['spring imports']+=int('import org.springframework.' in s)
        package=re.search(r'(?m)^package (\S+)',s)
        for f in funcs:
            a=f.parent
            name=f.text.decode()
            names[name]+=1
            if a.parent.type=='class_body' and package:
                owner=a.parent.parent.child_by_field_name('name')
                if owner and not any(c.type=="modifiers" and b"private" in c.text.split() for c in a.children):qualified[package[1]+'.'+owner.text.decode(),name]+=1
        if '@RestController' not in s or not path.endswith('Controller.kt'):continue
        stats['controllers']+=1
        imports={x.split('.')[-1]:x for x in re.findall(r'(?m)^import ([\w.]+)$',s)}
        for var,typ in re.findall(r'private val (\w+): (\w+Service)\b',s):
            if typ not in imports:continue
            for m in re.finditer(r'\b'+var+r'\.(\w+)\(',s):
                calls.append((imports[typ],m[1],path,s.count('\n',0,m.start())+1))
    print(folder.name,len(items),n,lines,errors,round((scan-start)*1000),round((now()-scan)*1000),flush=True)
print(git('rev-parse','HEAD'))
visit(root,True)
print(stats,len(names),sum(names.values()),len(calls))
for counts in [[names[m] for t,m,*_ in calls],[qualified[t,m] for t,m,*_ in calls]]:
    print(Counter(min(2,x) for x in counts))
with open('calls.tsv','w') as out:
    for t,m,p,i in calls:print(p,i,t,m,names[m],qualified[t,m],sep='\t',file=out)
with tempfile.TemporaryDirectory() as d:
    folders=[]
    try:
        for delta in (0,2,6,12):
            folder=Path(d)/str(delta)
            git('worktree','add','-q','--detach',str(folder),'HEAD~'+str(delta))
            folders.append(folder)
            visit(folder)
    finally:
        for folder in folders:git('worktree','remove',str(folder))
