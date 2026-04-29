// Publish darbitex-supra-testfa companion to testnet (TKA + TKB FAs).
// Sender = 0x0047. Built with --bytecode-version 6 --language-version 1 (Supra requirement).
//
// Pre-req: aptos move build-publish-payload --named-addresses testfa=0x0047...
//          --bytecode-version 6 --language-version 1
//          --json-output-file /tmp/darbitex-supra-testfa-publish.json
//          (run from /home/rera/darbitex-supra-testfa)

const fs = require('fs');
const { SupraClient, SupraAccount, BCS } = require('supra-l1-sdk');

const RPC = 'https://rpc-testnet.supra.com';
const KEY = process.env.DEPLOYER_KEY;
if (!KEY) { console.error('DEPLOYER_KEY required'); process.exit(1); }
const PAYLOAD = '/tmp/darbitex-supra-testfa-publish.json';

(async () => {
  const c = await SupraClient.init(RPC);
  const sender = new SupraAccount(Uint8Array.from(Buffer.from(KEY.slice(2), 'hex')));
  console.log('sender:', sender.address().toString());
  const info = await c.getAccountInfo(sender.address());

  const p = JSON.parse(fs.readFileSync(PAYLOAD, 'utf8'));
  const metadata = Uint8Array.from(Buffer.from(p.args[0].value.slice(2), 'hex'));
  const moduleHexes = p.args[1].value;
  const modules = moduleHexes.map(h => Uint8Array.from(Buffer.from(h.slice(2), 'hex')));
  console.log(`metadata=${metadata.length}B, modules=${modules.length} (${modules.map(m => m.length).join(',')})`);

  const arg0 = BCS.bcsSerializeBytes(metadata);
  const ser1 = new BCS.Serializer();
  ser1.serializeU32AsUleb128(modules.length);
  for (const m of modules) {
    const inner = BCS.bcsSerializeBytes(m);
    ser1.serializeFixedBytes(inner);
  }
  const arg1 = ser1.getBytes();

  const tx = await c.createSerializedRawTxObject(
    sender.address(), info.sequence_number,
    '0x1', 'code', 'publish_package_txn',
    [], [arg0, arg1],
    { maxGas: 50_000n, gasUnitPrice: 100_000n }
  );
  console.log('publishing testfa...');
  let r;
  try {
    r = await c.sendTxUsingSerializedRawTransaction(
      sender, tx,
      { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } }
    );
  } catch (e) { console.error('ERR:', e.response?.status, JSON.stringify(e.response?.data).slice(0, 400)); process.exit(1); }
  console.log(`tx: ${r.txHash}`);
  await new Promise(s => setTimeout(s, 5000));
  const txJ = await (await fetch(`${RPC}/rpc/v3/transactions/${r.txHash}`)).json();
  const o = txJ?.output?.Move || {};
  console.log(`status: ${txJ.status}, gas: ${o.gas_used}, vm: ${o.vm_status}`);
})();
