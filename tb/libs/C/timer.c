#include <windows.h>

double c_timer(void)
{
    LARGE_INTEGER counter;
    LARGE_INTEGER frequency;

    QueryPerformanceFrequency(&frequency);
    QueryPerformanceCounter(&counter);

    // 두 호출의 반환값 차이가 호스트에서 경과한 초다. 시뮬레이션 클럭이나 가속기 실행 시간이 아니다.
    return (double)counter.QuadPart / (double)frequency.QuadPart;
}