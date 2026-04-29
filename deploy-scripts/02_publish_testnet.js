// Publish darbitex-supra to TESTNET via 0x1::code::publish_package_txn from 0x0047 hot wallet.
// Per Aptos darbitex testnet pattern (no resource account on testnet — fast iteration).
//
// Pre-req: aptos move build-publish-payload --named-addresses darbitex=0x0047... → /tmp/darbitex-supra-publish.json

const fs = require('fs');
const { SupraClient, SupraAccount, BCS } = require('supra-l1-sdk');

const RPC = 'https://rpc-testnet.supra.com';
const KEY = process.env.DEPLOYER_KEY;
if (!KEY) { console.error('DEPLOYER_KEY env var required'); process.exit(1); }
const PAYLOAD = '/tmp/darbitex-supra-publish.json';

(async () => {
  const c = await SupraClient.init(RPC);
  const sender = new SupraAccount(Uint8Array.from(Buffer.from(KEY.slice(2), 'hex')));
  console.log('chain_id:', c.chainId.value);
  console.log('sender:', sender.address().toString());
  const info = await c.getAccountInfo(sender.address());
  console.log('seq:', info.sequence_number);

  const p = JSON.parse(fs.readFileSync(PAYLOAD, 'utf8'));
  if (p.function_id !== '0x1::code::publish_package_txn') {
    throw new Error('unexpected function_id: ' + p.function_id);
  }

  const metadata = Uint8Array.from(Buffer.from(p.args[0].value.slice(2), 'hex'));
  const moduleHexes = p.args[1].value;
  const modules = moduleHexes.map(h => Uint8Array.from(Buffer.from(h.slice(2), 'hex')));
  console.log(`metadata: ${metadata.length}B, modules: ${modules.length} (${modules.map(m => m.length).join(',')})`);

  // Args: metadata: vector<u8>, code: vector<vector<u8>>
  const arg0 = BCS.bcsSerializeBytes(metadata);
  const ser1 = new BCS.Serializer();
  ser1.serializeU32AsUleb128(modules.length);
  for (const m of modules) {
    const lenSer = new BCS.Serializer();
    lenSer.serializeU32AsUleb128(m.length);
    ser1.serializeFixedBytes(lenSer.getBytes());
    ser1.serializeFixedBytes(m);
  }
  const arg1 = ser1.getBytes();

  const tx = await c.createSerializedRawTxObject(
    sender.address(), info.sequence_number,
    '0x1', 'code', 'publish_package_txn',
    [], [arg0, arg1],
    { maxGas: 50_000n, gasUnitPrice: 100_000n }
  );

  console.log('\nsubmitting publish_package_txn...');
  let result;
  try {
    result = await c.sendTxUsingSerializedRawTransaction(
      sender, tx,
      { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } }
    );
  } catch (e) {
    console.error('submit ERR:', e.response?.status, JSON.stringify(e.response?.data).slice(0, 800));
    process.exit(1);
  }
  console.log(`tx: ${result.txHash}`);

  await new Promise(r => setTimeout(r, 5000));
  const txUrl = `${RPC}/rpc/v3/transactions/${result.txHash}`;
  const r1 = await fetch(txUrl);
  const txJson = await r1.json();
  const o = txJson?.output?.Move || {};
  console.log(`status: ${txJson?.status}, gas: ${o.gas_used}, vm: ${o.vm_status}`);
  if (txJson?.status !== 'Success') {
    console.log('FULL OUTPUT:', JSON.stringify(o).slice(0, 1500));
  }
})();
