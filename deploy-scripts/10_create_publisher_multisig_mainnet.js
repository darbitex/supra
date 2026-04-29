// Create darbitex Supra mainnet PUBLISHER multisig 1/5 (per feedback_mainnet_deploy_sop.md).
//
// Owners = mirror Aptos darbitex publisher (0xc988d39a...):
//   - 0x0047a3e13465172e10661e20b7b618235e9c7e62a365d315e91cf1ef647321c9 (creator + owner)
//   - 0x13f0c2edebcb9df033875af75669520994ab08423fe86fa77651cebbc5034a65
//   - 0xf6e1d1fdc2de9d755f164bdbf6153200ed25815c59a700ba30fb6adf8eb1bda1
//   - 0xc257b12ef33cc0d221be8eecfe92c12fda8d886af8229b9bc4d59a518fa0b093
//   - 0xa1189e559d1348be8d55429796fd76bf18001d0a2bd4e9f8b24878adcbd5e84a
//
// Threshold 1/5 at launch (per SOP) — single owner can solo-execute publish + init.
// Will raise to 3/5 AFTER smoke verification.

const { SupraClient, SupraAccount, BCS, TxnBuilderTypes } = require('supra-l1-sdk');

const RPC = 'https://rpc-mainnet.supra.com';
const KEY = process.env.CREATOR_KEY;
if (!KEY) { console.error('CREATOR_KEY env var required (0x0047 ed25519 priv hex)'); process.exit(1); }

const ADDITIONAL_OWNERS = [
  '0x13f0c2edebcb9df033875af75669520994ab08423fe86fa77651cebbc5034a65',
  '0xf6e1d1fdc2de9d755f164bdbf6153200ed25815c59a700ba30fb6adf8eb1bda1',
  '0xc257b12ef33cc0d221be8eecfe92c12fda8d886af8229b9bc4d59a518fa0b093',
  '0xa1189e559d1348be8d55429796fd76bf18001d0a2bd4e9f8b24878adcbd5e84a',
];
const THRESHOLD = 1n;
const TIMEOUT_DURATION = 86400n;

(async () => {
  const c = await SupraClient.init(RPC);
  const sender = new SupraAccount(Uint8Array.from(Buffer.from(KEY.slice(2), 'hex')));
  console.log(`creator: ${sender.address().toString()}`);
  const info = await c.getAccountInfo(sender.address());
  console.log(`creator seq: ${info.sequence_number}`);

  const ser0 = new BCS.Serializer();
  ser0.serializeU32AsUleb128(ADDITIONAL_OWNERS.length);
  for (const o of ADDITIONAL_OWNERS) TxnBuilderTypes.AccountAddress.fromHex(o).serialize(ser0);
  const arg0 = ser0.getBytes();
  const arg1 = BCS.bcsSerializeUint64(THRESHOLD);
  const ser2 = new BCS.Serializer(); ser2.serializeU32AsUleb128(0);
  const arg2 = ser2.getBytes();
  const ser3 = new BCS.Serializer(); ser3.serializeU32AsUleb128(0);
  const arg3 = ser3.getBytes();
  const arg4 = BCS.bcsSerializeUint64(TIMEOUT_DURATION);

  const tx = await c.createSerializedRawTxObject(
    sender.address(), info.sequence_number, '0x1', 'multisig_account', 'create_with_owners',
    [], [arg0, arg1, arg2, arg3, arg4],
    { maxGas: 5_000n, gasUnitPrice: 100_000n }
  );
  console.log('\nsubmitting create_with_owners (1/5)...');
  let result;
  try {
    result = await c.sendTxUsingSerializedRawTransaction(
      sender, tx,
      { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } }
    );
  } catch (e) {
    console.error('submit ERR:', e.response?.status, JSON.stringify(e.response?.data).slice(0, 400));
    process.exit(1);
  }
  console.log(`tx: ${result.txHash}`);

  await new Promise(s => setTimeout(s, 5000));
  const txJson = await (await fetch(`${RPC}/rpc/v3/transactions/${result.txHash}`)).json();
  const o = txJson?.output?.Move || {};
  console.log(`status: ${txJson?.status}, gas: ${o.gas_used}, vm: ${o.vm_status}`);

  // Find multisig address from CoinRegisterEvent (auto-emitted on multisig acc creation)
  for (const ev of o.events || []) {
    if (ev.type?.includes('CoinRegisterEvent')) {
      const acc = ev.guid?.account_address;
      if (acc && acc !== '0x0' && acc !== sender.address().toString()) {
        console.log(`\n*** PUBLISHER MULTISIG: ${acc} ***`);
      }
    }
  }
})();
