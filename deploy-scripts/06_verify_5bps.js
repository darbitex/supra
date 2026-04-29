// Verify 5 bps SWAP_FEE_BPS is live on testnet by reading fee_per_share before/after a swap.
const { SupraClient, SupraAccount, BCS, TxnBuilderTypes } = require('supra-l1-sdk');

const RPC = 'https://rpc-testnet.supra.com';
const KEY = process.env.DEPLOYER_KEY;
const PKG = '0x0047a3e13465172e10661e20b7b618235e9c7e62a365d315e91cf1ef647321c9';
const POOL = '0xa93e521007f55ac1fda6d393a49a785951887509f258e1ea15fa8632281b15f6';
const TKA = '0x82612bf632b6d10af6a63f3f7dab5f977449b35cd84410088a8129077101e300';
const TKB = '0xc6eb6cd13f5c2cb03ff38ea33b183b6c24f1d46d01502f8244a6790423d96803';

const SWAP_AMT = 100_000_00000000n;  // 100k tokens

async function view(fn, args = []) {
  const r = await fetch(`${RPC}/rpc/v1/view`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ function: fn, type_arguments: [], arguments: args }),
  });
  return (await r.json()).result;
}
function addrArg(addr) {
  const s = new BCS.Serializer();
  TxnBuilderTypes.AccountAddress.fromHex(addr).serialize(s);
  return s.getBytes();
}

(async () => {
  const c = await SupraClient.init(RPC);
  const sender = new SupraAccount(Uint8Array.from(Buffer.from(KEY.slice(2), 'hex')));
  const me = sender.address().toString();

  const before = await view(`${PKG}::pool::lp_fee_per_share`, [POOL]);
  const reservesBefore = await view(`${PKG}::pool::reserves`, [POOL]);
  const supply = (await view(`${PKG}::pool::lp_supply`, [POOL]))[0];
  console.log(`pre-swap fee_per_share: a=${before[0]}, b=${before[1]}`);
  console.log(`reserves: a=${reservesBefore[0]}, b=${reservesBefore[1]}`);
  console.log(`lp_supply: ${supply}`);

  const deadline = BigInt(Math.floor(Date.now() / 1000) + 3600);
  const info = await c.getAccountInfo(sender.address());
  const tx = await c.createSerializedRawTxObject(
    sender.address(), info.sequence_number, PKG, 'arbitrage', 'swap_entry',
    [],
    [addrArg(TKA), addrArg(TKB), BCS.bcsSerializeUint64(SWAP_AMT), BCS.bcsSerializeUint64(0n), BCS.bcsSerializeUint64(deadline)],
    { maxGas: 30_000n, gasUnitPrice: 100_000n }
  );
  console.log(`\nswap ${SWAP_AMT} A→B...`);
  const r = await c.sendTxUsingSerializedRawTransaction(sender, tx,
    { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } });
  console.log(`tx: ${r.txHash}`);
  await new Promise(s => setTimeout(s, 4000));

  const after = await view(`${PKG}::pool::lp_fee_per_share`, [POOL]);
  console.log(`\npost-swap fee_per_share: a=${after[0]}, b=${after[1]}`);
  const dA = BigInt(after[0]) - BigInt(before[0]);
  console.log(`delta_a: ${dA}`);

  // Expected: fee = SWAP_AMT * SWAP_FEE_BPS / 10000
  // Per-share-delta = fee * SCALE / lp_supply = fee * 1e12 / supply
  const SCALE = 1_000_000_000_000n;
  const expected_5bps_fee = SWAP_AMT * 5n / 10000n;
  const expected_1bps_fee = SWAP_AMT * 1n / 10000n;
  const expected_delta_5 = expected_5bps_fee * SCALE / BigInt(supply);
  const expected_delta_1 = expected_1bps_fee * SCALE / BigInt(supply);
  console.log(`\nexpected delta if 5 bps: ${expected_delta_5}`);
  console.log(`expected delta if 1 bps: ${expected_delta_1}`);
  console.log(`actual delta_a: ${dA}`);
  if (dA === expected_delta_5) console.log('✓ 5 BPS CONFIRMED');
  else if (dA === expected_delta_1) console.log('✗ STILL 1 BPS — upgrade did not apply');
  else console.log(`? Unexpected. Math: fee=${expected_5bps_fee}, supply=${supply}`);
})();
