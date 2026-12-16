/* use: call shipped_fn from libshipped.so; main returns 0 only if it returns 7. */
extern int shipped_fn(void); int main(void){return shipped_fn()==7?0:1;}
