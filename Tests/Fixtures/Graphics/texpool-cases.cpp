int main() {
    {
        TexPool pool;
        TEXFBO small = pool.request(32, 32);
        pool.release(small);
        TEXFBO huge = pool.request(4096, 4096);
        assert(!TEXFBO::deletes.count(huge.tex)); // Still live at full dimensions.
        assert(huge.width == 4096 && huge.height == 4096);
        pool.release(huge);
        assert(TEXFBO::deletes[huge.tex] == 1);
        assert(!TEXFBO::deletes.count(small.tex)); // Reject before evicting useful cache.
        assert(pool.p->memSize == 4096 && pool.p->objCount == 1);
        TEXFBO hit = pool.request(32, 32);
        assert(hit.tex == small.tex && pool.p->memSize == 0);
        pool.release(hit);
        TEXFBO hugeAgain = pool.request(4096, 4096);
        assert(hugeAgain.tex != huge.tex);
        pool.release(hugeAgain);
    }
    {
        TexPool pool(400);
        TEXFBO exact = pool.request(10, 10);
        pool.release(exact);
        assert(pool.p->memSize == 400 && !TEXFBO::deletes.count(exact.tex));
        TEXFBO a = pool.request(8, 8), b = pool.request(8, 8);
        pool.release(a);
        assert(TEXFBO::deletes[exact.tex] == 1 && pool.p->memSize == 256);
        pool.release(b);
        assert(TEXFBO::deletes[a.tex] == 1 && pool.p->memSize == 256);
        assert(pool.request(8, 8).tex == b.tex);
        TEXFBO::fini(b);
    }
    {
        TexPool pool;
        std::vector<TEXFBO> live;
        for (unsigned i = 0; i < 65536; ++i)
            live.push_back(pool.request(1, 1));
        for (auto &obj : live)
            pool.release(obj);
        assert(pool.p->objCount == 65536 && pool.p->memSize == 262144);
        TEXFBO exactBudget = pool.request(1000, 5000);
        pool.release(exactBudget);
        assert(pool.p->memSize == pool.p->maxMemSize);
        assert(pool.p->priorityQueue.size() == 1 && pool.p->objCount == 1);
        assert(pool.request(1000, 5000).tex == exactBudget.tex);
        assert(pool.p->memSize == 0 && pool.p->objCount == 0);
        TEXFBO::fini(exactBudget);
    }
    {
        TexPool pool(0);
        TEXFBO obj = pool.request(1, 1);
        pool.release(obj);
        assert(pool.p->objCount == 0 && pool.p->memSize == 0);
    }
    {
        TexPool pool;
        TEXFBO oversized;
        TEXFBO::init(oversized);
        oversized.width = oversized.height = 65535;
        pool.release(oversized); // Byte accounting must not overflow signed int/uint32.
        assert(pool.p->objCount == 0 && TEXFBO::deletes[oversized.tex] == 1);
        pool.disable();
        TEXFBO disabled = pool.request(4, 4);
        pool.release(disabled);
        assert(TEXFBO::deletes[disabled.tex] == 1);
    }
#ifdef TEXPOOL_CAN_CLEAR
    {
        // Emptied on a memory notice: everything cached is deleted once, what is
        // in use is not touched, and the pool keeps working.
        TexPool pool;
        TEXFBO used = pool.request(8, 8), one = pool.request(8, 8), two = pool.request(4, 4);
        const unsigned first = one.tex, second = two.tex;
        pool.release(one);
        pool.release(two);
        pool.clear();
        assert(TEXFBO::deletes[first] == 1 && TEXFBO::deletes[second] == 1);
        assert(TEXFBO::deletes[used.tex] == 0);
        assert(pool.p->objCount == 0 && pool.p->memSize == 0);
        pool.release(used);
        assert(pool.p->objCount == 1 && pool.request(8, 8).tex == used.tex);
        TEXFBO::fini(used);
        pool.clear();
    }
#endif
    std::cout << "texpool actual-source fixture: PASS\n";
}
