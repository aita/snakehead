# statistics: NormalDist and median_grouped, typed.
from statistics import NormalDist, StatisticsError, median_grouped


def show() -> None:
    iq = NormalDist(100.0, 15.0)
    print(iq, iq.mean, iq.median, iq.mode, iq.stdev, iq.variance)
    print(iq.cdf(130.0), iq.pdf(100.0), iq.inv_cdf(0.99), iq.zscore(130.0))
    print(iq.inv_cdf(0.000001), iq.inv_cdf(0.3), iq.inv_cdf(1 - 1e-12))
    print(iq.quantiles())
    n = NormalDist.from_samples([2.5, 3.1, 2.1, 3.4, 2.7, 2.9])
    print(n)
    print(iq + 5.0, iq - 5.0, iq * 2.0, iq / -5.0, -iq, +iq)
    print(iq + n, iq - n)
    print(NormalDist(2.4, 1.6).overlap(NormalDist(3.2, 2.0)), n.overlap(n))
    print(iq == NormalDist(100.0, 15.0), iq != n, hash(iq) == hash(NormalDist(100.0, 15.0)), len({iq, NormalDist(100.0, 15.0)}))
    print(5.0 + iq, 200.0 - iq, 2.0 * iq, -2.0 * iq, iq - 3.5, 0.5 + iq)
    print(NormalDist(), NormalDist(5.0).stdev)
    print(iq.samples(3, seed=42))
    print(len(iq.samples(4)))
    print(median_grouped([1, 2, 2, 3, 4, 4, 4, 4, 4, 5]), median_grouped([52, 52, 53, 54]))
    print(median_grouped([1, 3, 3, 5, 7], interval=2), median_grouped([15.0]))
    for bad in [-1.0]:
        try:
            NormalDist(0.0, bad)
        except StatisticsError as e:
            print(e)
    zero = NormalDist(1.0, 0.0)
    for k in range(5):
        try:
            if k == 0:
                zero.pdf(1.0)
            elif k == 1:
                zero.cdf(1.0)
            elif k == 2:
                zero.zscore(1.0)
            elif k == 3:
                zero.overlap(iq)
            else:
                iq.inv_cdf(1.0)
        except StatisticsError as e:
            print(e)
    try:
        median_grouped([])
    except StatisticsError as e:
        print(e)


show()
