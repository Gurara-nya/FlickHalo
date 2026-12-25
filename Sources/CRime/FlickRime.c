#include "FlickRime.h"
#include "rime_api.h"
#include <dlfcn.h>
#include <string.h>

static RimeApi *api;
static RimeSessionId session;

bool fh_open(const char *library, const char *data, const char *user) {
    if (session) return false;
    RIME_STRUCT(RimeTraits, traits);
    traits.shared_data_dir = data;
    traits.user_data_dir = user;
    traits.app_name = "rime.flickhalo";
    traits.min_log_level = 3;
    traits.log_dir = "";
    if (!api) {
        void *handle = dlopen(library, RTLD_NOW | RTLD_LOCAL);
        if (!handle) return false;
        RimeApi *(*get)(void) = dlsym(handle, "rime_get_api");
        if (!get || !(api = get())) return false;
        api->setup(&traits);
    }
    api->initialize(&traits);
    session = api->create_session();
    if (session && api->select_schema(session, "pinyin_simp")) {
        api->set_option(session, "ascii_mode", False);
        return true;
    }
    if (session) api->destroy_session(session);
    session = 0;
    api->finalize();
    return false;
}

void fh_close(void) {
    if (!session) return;
    api->destroy_session(session);
    session = 0;
    api->finalize();
}

bool fh_type(int code) { return session && api->process_key(session, code, 0); }
bool fh_select(unsigned int index) { return session && api->select_candidate(session, index); }
void fh_clear(void) { if (session) api->clear_composition(session); }
const char *fh_input(void) { return session ? api->get_input(session) : NULL; }

void fh_read(void *context, FHString output, int limit) {
    if (!session) return;
    RIME_STRUCT(RimeCommit, text);
    if (api->get_commit(session, &text)) {
        if (text.text) output(context, 0, text.text);
        api->free_commit(&text);
    }
    RIME_STRUCT(RimeContext, ctx);
    if (api->get_context(session, &ctx)) {
        if (ctx.composition.preedit) output(context, 1, ctx.composition.preedit);
        api->free_context(&ctx);
    }
    RimeCandidateListIterator it = {0};
    if (api->candidate_list_begin(session, &it)) {
        while (limit-- > 0 && api->candidate_list_next(&it))
            output(context, 2, it.candidate.text);
        api->candidate_list_end(&it);
    }
}
