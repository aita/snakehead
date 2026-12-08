// The finalizer check's driver: the script makes a Greedy and drops it; the collection at
// depth 0 finalizes it.
import snakehead;
import greedy;
import greedy_drop;

namespace {

void run()
{
    snakehead::guarded_call([] { snk::greedy_drop::drop(); });
    snakehead::collect();
    snakehead::print("not reached");
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
