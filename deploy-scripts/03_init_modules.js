// Init darbitex-supra modules: pool_factory::init_factory + coin_wrapper::init_wrapper.
// Sender = 0x0047 hot wallet (= @darbitex on testnet).

const { SupraClient, SupraAccount, BCS } = require('supra-l1-sdk');

const RPC = 'https://rpc-testnet.supra.com';
const KEY = process.env.DEPLOYER_KEY;
if (!KEY) { console.error('DEPLOYER_KEY required'); process.exit(1); }
const PKG = '0x0047a3e13465172e10661e20b7b618235e9c7e62a365d315e91cf1ef647321c9';

async function pollTx(c, sender, hash) {
  for (let i = 0; i < 15; i++) {
    await new Promise(r => setTimeout(r, 2000));
    try { const d = await c.getTransactionDetail(sender.address(), hash); if (d && d.status !== 'Pending') return d; } catch {}
  }
  return null;
}

async function submit(c, sender, label, mod, fn, args) {
  const info = await c.getAccountInfo(sender.address());
  const tx = await c.createSerializedRawTxObject(
    sender.address(), info.sequence_number,
    PKG, mod, fn, [], args,
    { maxGas: 30_000n, gasUnitPrice: 100_000n }
  );
  console.log(`  → ${label}...`);
  let result;
  try {
    result = await c.sendTxUsingSerializedRawTransaction(
      sender, tx,
      { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } }
    );
  } catch (e) {
    console.error(`     submit ERR:`, e.response?.status, JSON.stringify(e.response?.data).slice(0, 400));
    return null;
  }
  const d = await pollTx(c, sender, result.txHash);
  const status = d?.status || 'Unknown';
  const vm = d?.vm_status || '?';
  console.log(`     ${status} gas=${d?.gasUsed} tx=${result.txHash}`);
  if (status !== 'Success') console.log(`     vm: ${vm}`);
  return result.txHash;
}

(async () => {
  const c = await SupraClient.init(RPC);
  const sender = new SupraAccount(Uint8Array.from(Buffer.from(KEY.slice(2), 'hex')));
  console.log(`sender: ${sender.address().toString()}`);

  // Empty signer-only entries: no args needed (deployer is auto-passed)
  await submit(c, sender, 'init_factory', 'pool_factory', 'init_factory', []);
  await submit(c, sender, 'init_wrapper', 'coin_wrapper', 'init_wrapper', []);

  // Verify via view fns
  console.log('\n=== verifying init ===');
  const fr = await fetch(`${RPC}/rpc/v1/view`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ function: `${PKG}::pool_factory::get_all_pools`, type_arguments: [], arguments: [] }),
  });
  const fj = await fr.json();
  console.log('factory pools:', fj.result || fj);

  const wr = await fetch(`${RPC}/rpc/v1/view`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ function: `${PKG}::coin_wrapper::is_initialized`, type_arguments: [], arguments: [] }),
  });
  const wj = await wr.json();
  console.log('wrapper init:', wj.result || wj);
})();
