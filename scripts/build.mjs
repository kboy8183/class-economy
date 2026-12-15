import { cp, mkdir, writeFile } from 'node:fs/promises';
await mkdir('dist',{recursive:true});
await cp('public','dist',{recursive:true});
if(process.env.SUPABASE_URL && process.env.SUPABASE_PUBLISHABLE_KEY){
 await writeFile('dist/config.js',`window.APP_CONFIG = ${JSON.stringify({supabaseUrl:process.env.SUPABASE_URL,supabaseKey:process.env.SUPABASE_PUBLISHABLE_KEY})};\n`);
}
console.log('Static build ready: dist');
