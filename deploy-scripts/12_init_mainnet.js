// Init darbitex Supra mainnet modules: pool_factory::init_factory + coin_wrapper::init_wrapper.
// Both via 1/5 multisig single-tx propose+execute (deployer = multisig).

const { SupraClient, SupraAccount, BCS, HexString } = require('supra-l1-sdk');

const RPC = 'https://rpc-mainnet.supra.com';
const KEY = process.env.DEPLOYER_KEY;
const MULTISIG = '0x7599baa7163c9a7ed764979c14ea4731180cae919adec75af4a4f44975117807';

async function pollTx(c, sender, hash) {
  for (let i = 0; i < 25; i++) {
    await new Promise(r => setTimeout(r, 3000));
    try { const d = await c.getTransactionDetail(sender.address(), hash); if (d && d.status !== 'Pending') return d; } catch {}
  }
  return null;
}

async function submitMultisig(c, sender, label, multisigAddr, modAddrModName, fn, typeArgs, args, maxGas = 5_000n) {
  const [modAddr, modName] = modAddrModName.split('::');
  const info1 = await c.getAccountInfo(sender.address());
  const proposeTx = await c.createSerializedRawTxObjectToCreateMultisigTx(
    sender.address(), info1.sequence_number,
    new HexString(multisigAddr),
    modAddr, modName, fn, typeArgs, args,
    { maxGas: 5_000n, gasUnitPrice: 100_000n }
  );
  console.log(`  → [propose] ${label}...`);
  const r1 = await c.sendTxUsingSerializedRawTransaction(sender, proposeTx,
    { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } });
  const d1 = await pollTx(c, sender, r1.txHash);
  if (d1?.status !== 'Success') { console.error(`     propose FAILED: ${d1?.vm_status} tx=${r1.txHash}`); return null; }
  console.log(`     ✓ propose tx=${r1.txHash}`);

  const info2 = await c.getAccountInfo(sender.address());
  const execTx = c.createSerializedMultisigPayloadRawTxObject(
    sender.address(), info2.sequence_number,
    new HexString(multisigAddr),
    modAddr, modName, fn, typeArgs, args,
    { maxGas, gasUnitPrice: 10_000n }
  );
  console.log(`  → [execute] ${label}...`);
  let r2;
  try {
    r2 = await c.sendTxUsingSerializedRawTransaction(sender, execTx,
      { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } });
  } catch (e) {
    console.error('  execute submit ERR:', e.response?.status, JSON.stringify(e.response?.data).slice(0, 400));
    return null;
  }
  const d2 = await pollTx(c, sender, r2.txHash);
  if (d2?.status !== 'Success') { console.error(`     execute FAILED: ${d2?.vm_status} tx=${r2.txHash}`); return null; }
  console.log(`     ✓ execute gas=${d2.gasUsed} tx=${r2.txHash}`);
  return d2;
}

(async () => {
  const c = await SupraClient.init(RPC);
  const sender = new SupraAccount(Uint8Array.from(Buffer.from(KEY.slice(2), 'hex')));
  console.log(`sender: ${sender.address().toString()}`);

  console.log('\n=== init_factory ===');
  await submitMultisig(c, sender, 'init_factory', MULTISIG,
    `${MULTISIG}::pool_factory`, 'init_factory', [], [], 10_000n);

  console.log('\n=== init_wrapper ===');
  await submitMultisig(c, sender, 'init_wrapper', MULTISIG,
    `${MULTISIG}::coin_wrapper`, 'init_wrapper', [], [], 10_000n);

  // Verify
  console.log('\n=== verify ===');
  const fr = await fetch(`${RPC}/rpc/v1/view`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ function: `${MULTISIG}::pool_factory::get_all_pools`, type_arguments: [], arguments: [] }),
  });
  console.log('factory pools:', JSON.stringify((await fr.json()).result));

  const wr = await fetch(`${RPC}/rpc/v1/view`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ function: `${MULTISIG}::coin_wrapper::is_initialized`, type_arguments: [], arguments: [] }),
  });
  console.log('wrapper init:', JSON.stringify((await wr.json()).result));
})();
