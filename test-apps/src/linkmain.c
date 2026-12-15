/* linkmain: linked against libfoo.so.3, which fixture trees do not ship. */
extern int foo_stub(void); int main(void){return foo_stub();}
