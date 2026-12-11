// Price tags in the store: a price typed in by hand, and where to look one up.
import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 11, 20);

  test('a typed price becomes the tag, with its shop and day', () {
    final p = Product(id: 'store-pedal-drive', name: 'Overdrive pedal');
    expect(PriceTag.of(p).price, isNull);
    enterPrice(p, 'amazon', 49.99, now: now);
    final t = PriceTag.of(p);
    expect(t.label, r'$49.99');
    expect(t.shop, 'Amazon');
    expect(t.source, 'entered');
    expect(t.age(now), 'today');
  });

  test('typing again replaces that shop only; the cheapest wins', () {
    final p = Product(id: 'x', name: 'X', offers: [Offer(seller: 'eBay', price: 40, currency: 'USD', seen: now, source: 'fetched')]);
    enterPrice(p, 'walmart', 60, now: now);
    enterPrice(p, 'walmart', 35, now: now);
    expect(p.offers.where((o) => o.seller == 'Walmart'), hasLength(1));
    expect(PriceTag.of(p).shop, 'Walmart');
    expect(PriceTag.of(p).label, r'$35.00');
    // Survives the file.
    final back = Product.fromJson(p.toJson())!;
    expect(PriceTag.of(back).source, 'entered');
  });

  test('only approved shops, only real prices', () {
    final p = Product(id: 'x', name: 'X');
    expect(() => enterPrice(p, 'reverb', 10, now: now), throwsArgumentError);
    expect(() => enterPrice(p, 'amazon', 0, now: now), throwsArgumentError);
  });

  test('shop searches', () {
    expect(shopSearch('amazon', 'Overdrive pedal').toString(), 'https://www.amazon.com/s?k=Overdrive+pedal');
    expect(shopSearch('ebay', 'Electric guitar · red').toString(), 'https://www.ebay.com/sch/i.html?_nkw=Electric+guitar+red');
    expect(shopSearch('walmart', 'Practice amp').toString(), 'https://www.walmart.com/search?q=Practice+amp');
    expect(shopQuery(Product(id: 'm', name: 'M', maker: 'MOTU', model: '828'), 'Interface'), 'MOTU 828');
    expect(shopQuery(null, 'Delay pedal'), 'Delay pedal');
  });
}
