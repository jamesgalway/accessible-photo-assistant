import { readdir,readFile } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';
for(const folder of ['server','tools','tests']){
  for(const name of await readdir(folder))if(name.endsWith('.mjs')){
    const result=spawnSync(process.execPath,['--check',folder+'/'+name],{encoding:'utf8'});
    if(result.status!==0){process.stderr.write(result.stderr);process.exit(1);}
  }
}
console.log('JavaScript syntax passed.');
