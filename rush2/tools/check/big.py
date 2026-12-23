# big.py N: a program of about 36 * N lines that looks like ordinary code; every part has names of its own
import sys
n=int(sys.argv[1])
P='''struct Item@ { name: str, count: int = 0, price: f64 }
enum State@ { Idle, Busy(int), Failed(str) }
impl Item@ {
    fn total(self) -> f64 { self.price * self.count }
    fn add(mut self, n: int) { self.count += n }
}
fn parse@(line: str) -> Item@ ! Error {
    let parts = line.split(",").collect()
    if parts.len() != 3 { return Err(f"{line} has {parts.len()} parts") }
    let count = int.parse(parts[1])?
    let price = f64.parse(parts[2])?
    Ok(Item@(parts[0], count, price))
}
fn state@(n: int) -> State@ {
    match n {
        0 => Idle
        1..=9 => Busy(n)
        _ => Failed(f"too many: {n}")
    }
}
fn sum@(items: [Item@]) -> f64 {
    mut s = 0.0
    for it in items { s += it.total() }
    let best = items.map(|i| i.price).max() ?? 0.0
    s + best * 2
}
fn run@(text: str) -> int ! Error {
    mut items: List<Item@> = []
    mut seen: Map<str, int> = {}
    for line in text.lines() {
        let it = parse@(line)?
        seen.entry(it.name, 0) += 1
        items.push(it)
    }
    for i in 0..items.len() { items[i].add(i % 3) }
    let level = match state@(items.len()) { State@.Idle => 0, State@.Busy(k) => k, State@.Failed(_) => -1 }
    Ok(int(sum@(items)) + level + seen.len())
}
'''
out=[P.replace('@',str(i)).replace('0 => Idle','0 => State%d.Idle'%i).replace('=> Busy(n)','=> State%d.Busy(n)'%i).replace('_ => Failed(','_ => State%d.Failed('%i) for i in range(n)]
sys.stdout.write('\n'.join(out)+'\nfn main() { print(run0("a,1,2.5") ?? 0) }\n')
